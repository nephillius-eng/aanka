import AppKit

final class SelectionEngineInput {
    let painting: Painting
    let layer: PaintLayer?
    let merged: Bool
    let references: Set<UUID>?
    private let dx: Int
    private let dy: Int
    var result: SelectionMask

    init(painting: Painting, layer: PaintLayer?, merged: Bool, references: Set<UUID>?) {
        self.painting = painting
        self.layer = layer
        self.merged = merged
        self.references = references
        let origin = layer.map(painting.absoluteOffset) ?? .zero
        dx = Int(origin.x.rounded())
        dy = Int(origin.y.rounded())
        result = SelectionMask(width:painting.width,height:painting.height)
    }

    func read(key: TileKey,destination: UnsafeMutablePointer<UInt16>) -> Bool {
        if let references {
            guard let tile = TileCompositor(painting:painting,key:key,referenceLayers:references).render() else { return false }
            return Self.copy(tile,to:destination)
        }
        if merged {
            guard let tile = painting.renderedTile(key) else { return false }
            return Self.copy(tile,to:destination)
        }
        guard let layer else { return false }
        let x = key.x*tileSize-dx, y = key.y*tileSize-dy
        let first = tileAddress(x,y).key
        if x == first.x*tileSize && y == first.y*tileSize {
            guard let tile = layer.tiles[first] else { return false }
            return Self.copy(tile,to:destination)
        }
        let last = tileAddress(x+tileSize-1,y+tileSize-1).key
        var hasData = false
        for ty in first.y...last.y {
            for tx in first.x...last.x {
                let source = TileKey(x:tx,y:ty)
                guard let tile = layer.tiles[source] else { continue }
                if !hasData { destination.update(repeating:0,count:tileByteCount); hasData = true }
                let left = max(x,tx*tileSize), right = min(x+tileSize,(tx+1)*tileSize)
                let top = max(y,ty*tileSize), bottom = min(y+tileSize,(ty+1)*tileSize)
                let channels = (right-left)*4
                for row in top..<bottom {
                    let sourceIndex = ((row-ty*tileSize)*tileSize+left-tx*tileSize)*4
                    let targetIndex = ((row-y)*tileSize+left-x)*4
                    for channel in 0..<channels { destination[targetIndex+channel] = tile.channel(sourceIndex+channel) }
                }
            }
        }
        return hasData
    }

    private static func copy(_ tile: Tile,to destination: UnsafeMutablePointer<UInt16>) -> Bool {
        if let words = tile.words {
            words.withUnsafeBufferPointer {
                if let base = $0.baseAddress { destination.update(from:base,count:tileByteCount) }
            }
        } else {
            for index in 0..<tileByteCount { destination[index] = UInt16(tile.bytes[index])*257 }
        }
        return true
    }

    static let readTile: AankaReadSelectionTile = { (context,x,y,pixels) in
        guard let context,let pixels else { return false }
        return Unmanaged<SelectionEngineInput>.fromOpaque(context).takeUnretainedValue()
            .read(key:TileKey(x:Int(x),y:Int(y)),destination:pixels)
    }

    static let writeTile: AankaWriteSelectionTile = { (context,x,y,coverage) in
        guard let context,let coverage else { return }
        let input = Unmanaged<SelectionEngineInput>.fromOpaque(context).takeUnretainedValue()
        input.result.store(Data(bytes:coverage,count:SelectionMask.count),at:TileKey(x:Int(x),y:Int(y)))
    }
}
