import AppKit

enum TransformMode: String, CaseIterable, Identifiable {
    case free = "Free", perspective = "Perspective", warp = "Warp"
    var id: Self { self }
}

private func minus(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
private func plus(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
private func scale(_ a: CGPoint, _ value: Double) -> CGPoint { CGPoint(x: a.x * value, y: a.y * value) }

struct TransformMapping {
    let source: CGRect
    let controls: [CGPoint]
    let mode: TransformMode
    var segments: Int { mode == .warp ? 2 : 1 }

    static func start(_ bounds: CGRect, mode: TransformMode) -> TransformMapping {
        let count = mode == .warp ? 2 : 1
        let dx = bounds.width / CGFloat(count)
        let dy = bounds.height / CGFloat(count)
        var points: [CGPoint] = []
        for row in 0...count {
            let y = bounds.minY + CGFloat(row) * dy
            for column in 0...count {
                points.append(CGPoint(x: bounds.minX + CGFloat(column) * dx, y: y))
            }
        }
        return TransformMapping(source: bounds, controls: points, mode: mode)
    }

    var scalePercent: CGSize {
        let x = minus(controls[1],controls[0]), y = minus(controls[segments+1],controls[0])
        return CGSize(width:hypot(x.x,x.y)*100/source.width,height:hypot(y.x,y.y)*100/source.height)
    }

    func scaling(width percentX: Double,height percentY: Double,fromCenter: Bool) -> TransformMapping? {
        guard mode == .free, (1...1000).contains(percentX), (1...1000).contains(percentY) else { return nil }
        let size = scalePercent
        guard size.width > 0, size.height > 0 else { return nil }
        let horizontal = minus(controls[1],controls[0]), vertical = minus(controls[2],controls[0])
        let x = scale(horizontal,percentX/size.width), y = scale(vertical,percentY/size.height)
        let anchor = fromCenter ? plus(controls[0],scale(plus(horizontal,vertical),0.5)) : controls[0]
        let top = fromCenter ? minus(anchor,scale(plus(x,y),0.5)) : anchor
        return TransformMapping(source:source,controls:[top,plus(top,x),plus(top,y),plus(plus(top,x),y)],mode:mode)
    }

    var bounds: CGRect {
        let x = controls.map(\.x), y = controls.map(\.y)
        return CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
    }

    func inverse() -> ((CGPoint) -> CGPoint?)? {
        let bounds = AankaRect(x:source.minX,y:source.minY,width:source.width,height:source.height)
        let points = controls.map { AankaPoint(x:$0.x,y:$0.y) }
        guard points.count == (mode == .warp ? 9 : 4),
              let handle = aanka_transform_create(bounds,points,points.count) else { return nil }
        let mapping = NativeTransform(handle)
        return { point in mapping.inverse(point) }
    }
}

private final class NativeTransform {
    private let handle: OpaquePointer

    init(_ handle: OpaquePointer) { self.handle = handle }

    deinit { aanka_transform_destroy(handle) }

    func inverse(_ point: CGPoint) -> CGPoint? {
        var mapped = AankaPoint()
        guard aanka_transform_inverse(handle,AankaPoint(x:point.x,y:point.y),&mapped) else { return nil }
        return CGPoint(x:mapped.x,y:mapped.y)
    }
}

final class RasterTransform {
    private struct Target {
        let layer: PaintLayer
        let origin: CGPoint
        let raster: [TileKey: Tile]
        let mask: [TileKey: Tile]?
        let rasterBounds: CGRect?
    }

    private weak var painting: Painting?
    private let samples: [Target]
    private let startingSelection: SelectionMask?
    private let selectionOnly: Bool
    let original: TransformMapping
    var current: TransformMapping
    private var didRender = false
    private var resultSelection: SelectionMask?

    init?(painting: Painting, mode: TransformMode, selectionOnly: Bool = false) {
        let activeMask = painting.selection
        let layers = selectionOnly ? [] : painting.movableLayers.flatMap { layer -> [PaintLayer] in
            guard layer.kind == .group else { return layer.kind == .raster ? [layer] : [] }
            return painting.layers.filter { $0.kind == .raster && painting.editable($0) && painting.ancestorIDs($0).contains(layer.id) }
        }
        let samples = layers.map {
            Target(layer: $0, origin: painting.absoluteOffset($0), raster: $0.tiles, mask: $0.mask,
                   rasterBounds: painting.contentBounds($0))
        }
        let content = samples.compactMap(\.rasterBounds).reduce(CGRect.null) { $0.union($1) }
        let scope = selectionOnly ? activeMask?.bounds : activeMask?.bounds ?? (content.isNull ? nil : content)
        guard let scope, !scope.isEmpty, selectionOnly || !samples.isEmpty else { return nil }
        self.painting = painting
        self.samples = samples
        self.startingSelection = activeMask
        self.selectionOnly = selectionOnly
        original = TransformMapping.start(scope, mode: mode)
        current = original
    }

    func preview() -> Bool {
        guard let painting else { return false }
        if current.controls == original.controls { cancel(); return true }
        let destination = current.bounds.integral
        guard let inverse = current.inverse(), destination.width <= 8192, destination.height <= 8192,
              destination.width * destination.height <= 20_000_000,
              original.source.union(destination).width * original.source.union(destination).height <= 29_900_000,
              abs(destination.minX) < 32768, abs(destination.minY) < 32768 else { return false }

        if !selectionOnly {
            for target in samples {
                let origin = target.origin
                let targetDepth = painting.depth
                let localSource = original.source.offsetBy(dx: -origin.x, dy: -origin.y)
                let localDestination = destination.offsetBy(dx: -origin.x, dy: -origin.y)
                let dirty = localDestination.union(localSource).integral
                var output = target.raster
                for key in SelectionMask.keys(in: dirty) {
                    var tile = output[key] ?? Tile(depth: targetDepth)
                    let area = key.rect.intersection(dirty).integral
                    for y in Int(area.minY)..<Int(area.maxY) {
                        for x in Int(area.minX)..<Int(area.maxX) {
                            let pixel = ((y - key.y * tileSize) * tileSize + x - key.x * tileSize) * 4
                            let worldX = x + Int(origin.x.rounded()), worldY = y + Int(origin.y.rounded())
                            let old = SIMD4<Float>(Float(tile.channel(pixel)), Float(tile.channel(pixel+1)),
                                                   Float(tile.channel(pixel+2)), Float(tile.channel(pixel+3)))
                            let coverage = startingSelection.map { Float($0.coverage(worldX,worldY)) / 255 }
                                ?? (localSource.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) ? 1 : 0)
                            let base = old * (1 - coverage)
                            let position = CGPoint(x: Double(worldX) + 0.5, y: Double(worldY) + 0.5)
                            let lifted = inverse(position).map { sampleRaster(target.raster, source: $0, origin: origin) } ?? .zero
                            if coverage == 0 && lifted.w == 0 { continue }
                            let combined = lifted + base * (1 - lifted.w / 65535)
                            func channel(_ i: Int) -> UInt16 { UInt16(clamping: Int(combined[i].rounded())) }
                            tile.put(SIMD4(channel(0), channel(1), channel(2), channel(3)), at: pixel)
                        }
                    }
                    output[key] = tile.hasAlpha ? tile : nil
                }
                target.layer.tiles = output
                if startingSelection == nil, let sourceMask = target.mask, target.layer.maskLinked {
                    target.layer.mask = transformedMask(sourceMask, target: target, inverse: inverse,
                                                         localSource: localSource, localDestination: localDestination,
                                                         depth: targetDepth)
                }
            }
        }

        if let startingSelection {
            var transformed = SelectionMask(width: painting.width, height: painting.height)
            for key in SelectionMask.keys(in: destination.intersection(transformed.canvas)) {
                var values = Data(repeating: 0, count: SelectionMask.count)
                let area = key.rect.intersection(transformed.canvas)
                for y in 0..<Int(area.height) {
                    for x in 0..<Int(area.width) {
                        let position = CGPoint(x: key.rect.minX + Double(x) + 0.5, y: key.rect.minY + Double(y) + 0.5)
                        if let source = inverse(position) {
                            values[y * tileSize + x] = UInt8(clamping: Int(interpolate(source) {
                                Float(startingSelection.coverage($0, $1))
                            }.rounded()))
                        }
                    }
                }
                transformed.store(values, at: key)
            }
            resultSelection = transformed
            painting.selection = transformed
            painting.selectionDidChange?()
        }
        didRender = true
        painting.redraw()
        return true
    }

    private func transformedMask(_ mask: [TileKey: Tile], target: Target,
                                 inverse: (CGPoint) -> CGPoint?, localSource: CGRect,
                                 localDestination: CGRect, depth: Int) -> [TileKey: Tile] {
        let background = target.layer.maskDefault
        var output = mask
        let affected = localSource.union(localDestination)
        for key in SelectionMask.keys(in: affected) {
            var tile = output[key] ?? Tile(depth: depth)
            let existing = output[key]
            var nonDefault = false
            for y in 0..<tileSize {
                for x in 0..<tileSize {
                    let local = CGPoint(x: key.rect.minX + Double(x) + 0.5, y: key.rect.minY + Double(y) + 0.5)
                    let i = (y * tileSize + x) * 4
                    var alpha = existing?.channel(i+3) ?? background
                    if affected.contains(local) {
                        if let original = inverse(plus(local, target.origin)) {
                            alpha = UInt16(clamping: Int(interpolate(minus(original,target.origin)) { sx,sy in
                                let address = tileAddress(sx,sy)
                                return Float(mask[address.key]?.channel(address.index+3) ?? background)
                            }.rounded()))
                        } else if localSource.contains(local) { alpha = background }
                    }
                    if alpha != background { nonDefault = true }
                    tile.put(SIMD4(0,0,0,alpha), at: i)
                }
            }
            output[key] = nonDefault ? tile : nil
        }
        return output
    }

    private func sampleRaster(_ tiles: [TileKey: Tile], source: CGPoint, origin: CGPoint) -> SIMD4<Float> {
        let x = source.x - 0.5, y = source.y - 0.5
        let sx = Int(floor(x)), sy = Int(floor(y))
        let fx = Float(x - Double(sx)), fy = Float(y - Double(sy))
        func pixel(_ px: Int, _ py: Int) -> SIMD4<Float> {
            let address = tileAddress(px - Int(origin.x.rounded()), py - Int(origin.y.rounded()))
            guard let tile = tiles[address.key] else { return .zero }
            let coverage = startingSelection.map { Float($0.coverage(px,py)) / 255 } ?? 1
            let i = address.index
            return SIMD4(Float(tile.channel(i)), Float(tile.channel(i+1)), Float(tile.channel(i+2)), Float(tile.channel(i+3))) * coverage
        }
        let top = pixel(sx,sy) * (1-fx) + pixel(sx+1,sy) * fx
        let bottom = pixel(sx,sy+1) * (1-fx) + pixel(sx+1,sy+1) * fx
        return top * (1-fy) + bottom * fy
    }

    private func interpolate(_ point: CGPoint, read: (Int,Int) -> Float) -> Float {
        let x = point.x - 0.5, y = point.y - 0.5
        let sx = Int(floor(x)), sy = Int(floor(y))
        let fx = Float(x-Double(sx)), fy = Float(y-Double(sy))
        let a = read(sx,sy) * (1-fx) + read(sx+1,sy) * fx
        let b = read(sx,sy+1) * (1-fx) + read(sx+1,sy+1) * fx
        return a * (1-fy) + b * fy
    }

    func cancel() {
        guard didRender else { return }
        for target in samples { target.layer.tiles = target.raster; target.layer.mask = target.mask }
        painting?.selection = startingSelection
        painting?.selectionDidChange?()
        painting?.redraw()
        didRender = false
    }

    @discardableResult func commit() -> Bool {
        guard preview(), let painting else { return false }
        guard didRender else { return true }
        let previous = samples.map { ($0.layer, $0.raster, $0.mask) }
        let next = samples.map { ($0.layer, $0.layer.tiles, $0.layer.mask) }
        let oldSelection = startingSelection, nextSelection = resultSelection ?? startingSelection
        func apply(_ entries: [(PaintLayer,[TileKey:Tile],[TileKey:Tile]?)], _ selection: SelectionMask?, to painting: Painting?) {
            for (layer, raster, mask) in entries { layer.tiles = raster; layer.mask = mask }
            painting?.selection = selection
            painting?.selectionDidChange?()
            painting?.redraw()
        }
        painting.record(selectionOnly ? "Transform Selection" : current.mode.rawValue + " Transform",
            undo: { [weak painting] in apply(previous, oldSelection, to: painting) },
            redo: { [weak painting] in apply(next, nextSelection, to: painting) }, documentChange: !selectionOnly)
        didRender = false
        return true
    }
}
