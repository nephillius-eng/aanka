import AppKit
import ImageIO
import UniformTypeIdentifiers

enum DrawingFileError: LocalizedError {
    case invalid, tooLarge, image, archive
    var errorDescription: String? {
        switch self {
        case .invalid: "This file does not contain a supported Aanka drawing."
        case .tooLarge: "The drawing exceeds Aanka’s current size limits."
        case .image: "Aanka could not read or write the image."
        case .archive: "Aanka could not create or read the drawing archive."
        }
    }
}

private struct StoredTile: Codable {
    var key: TileKey
    var pixels: Data
    var wide: Bool?
    var source: Data?

    init(_ key: TileKey, _ tile: Tile) {
        self.key = key
        pixels = tile.words?.withUnsafeBytes { Data($0) } ?? Data(tile.bytes)
        wide = tile.words == nil ? nil : true
        source = tile.sourceChannels
    }

    func extract() throws -> Tile {
        let expected = wide == true ? tileByteCount * 2 : tileByteCount
        guard pixels.count == expected, source == nil || source?.count == expected,
              (-2048...2048).contains(key.x), (-2048...2048).contains(key.y) else { throw DrawingFileError.invalid }
        var tile: Tile
        if wide == true {
            var words = [UInt16](repeating: 0, count: tileByteCount)
            _ = words.withUnsafeMutableBytes { pixels.copyBytes(to: $0) }
            tile = Tile(words: words)
        } else { tile = Tile(bytes: Array(pixels)) }
        tile.sourceChannels = source
        return tile
    }
}

private struct StoredLayer: Codable {
    var name: String
    var visible: Bool
    var locked: Bool
    var opacity: Double
    var blend: LayerBlend
    var tiles: [StoredTile]
    var id: UUID?
    var parent: UUID?
    var kind: LayerKind?
    var offset: CGPoint?
    var label: LayerLabel?
    var clipped: Bool?
    var alphaLocked: Bool?
    var draftLayer: Bool?
    var referenceLayer: Bool?
    var vectorMask: [VectorPath]?
    var adjustment: LayerAdjustment?
    var fill: LayerFill?
    var rulerScope: LayerRulerScope?
    var rulerInsideMask: Bool?
    var mask: [StoredTile]?
    var maskEnabled: Bool?
    var maskLinked: Bool?
    var maskDefault: UInt16?
    var paths: [VectorPath]?
    var lettering: Lettering?
    var pixelFrame: CGRect?
    var maskFrame: CGRect?

    init(_ layer: PaintLayer) {
        name = layer.name; visible = layer.visible; locked = layer.locked; opacity = layer.opacity
        blend = layer.blend; tiles = layer.tiles.map(StoredTile.init)
        id = layer.id; parent = layer.parent; kind = layer.kind; offset = layer.offset
        label = layer.label; clipped = layer.clipped
        alphaLocked = layer.alphaLocked; draftLayer = layer.draftLayer; referenceLayer = layer.referenceLayer
        adjustment = layer.adjustment
        fill = layer.fill
        vectorMask = layer.vectorMask; rulerScope = layer.rulerScope; rulerInsideMask = layer.rulerInsideMask
        mask = layer.mask?.map(StoredTile.init); maskEnabled = layer.maskEnabled
        maskDefault = layer.maskDefault; maskLinked = layer.maskLinked; paths = layer.paths
        lettering = layer.lettering
        pixelFrame = layer.pixelFrame; maskFrame = layer.maskFrame
    }

    func extract() throws -> PaintLayer {
        let layer = PaintLayer(name, kind: kind ?? .raster, id: id ?? UUID())
        let point = offset ?? .zero
        guard (0...1).contains(opacity), name.count <= 1024, abs(point.x) <= 65536, abs(point.y) <= 65536 else {
            throw DrawingFileError.invalid
        }
        layer.visible = visible; layer.locked = locked; layer.opacity = opacity; layer.blend = blend
        layer.parent = parent; layer.offset = point; layer.label = label ?? .none
        layer.clipped = clipped ?? false; layer.maskEnabled = maskEnabled ?? true; layer.maskDefault = maskDefault ?? 65535
        layer.maskLinked = maskLinked ?? true
        layer.alphaLocked = alphaLocked ?? false; layer.draftLayer = draftLayer ?? false
        layer.referenceLayer = referenceLayer ?? false; layer.vectorMask = vectorMask
        let generated = layer.kind == .adjustment || layer.kind == .fill
        guard (layer.kind == .adjustment) == (adjustment != nil), adjustment?.valid != false,
              (layer.kind == .fill) == (fill != nil),fill?.valid != false,
              !generated || (tiles.isEmpty && (paths ?? []).isEmpty) else {
            throw DrawingFileError.invalid
        }
        layer.adjustment = adjustment
        layer.fill = fill
        layer.rulerScope = rulerScope; layer.rulerInsideMask = rulerInsideMask ?? false
        layer.paths = paths ?? []
        guard lettering?.valid != false, lettering == nil || layer.kind == .text else { throw DrawingFileError.invalid }
        layer.lettering = lettering
        for rect in [pixelFrame, maskFrame].compactMap({ $0 }) {
            guard abs(rect.minX) <= 65536, abs(rect.minY) <= 65536,
                  rect.width <= 8192, rect.height <= 8192 else { throw DrawingFileError.invalid }
        }
        layer.pixelFrame = pixelFrame; layer.maskFrame = maskFrame
        let allPaths = layer.paths + (layer.vectorMask ?? [])
        guard allPaths.count <= 20000, (layer.vectorMask ?? []).allSatisfy({ $0.closed }),
              allPaths.allSatisfy({ $0.nodes.count <= 20000 && (0...8192).contains($0.width) &&
                  $0.nodes.allSatisfy { node in
                      [node.point, node.incoming, node.outgoing].compactMap { $0 }
                          .allSatisfy { abs($0.x) <= 131072 && abs($0.y) <= 131072 }
                  }
              }) else { throw DrawingFileError.invalid }
        func table(_ entries: [StoredTile]) throws -> [TileKey: Tile] {
            var result: [TileKey: Tile] = [:]
            for entry in entries {
                guard result[entry.key] == nil else { throw DrawingFileError.invalid }
                result[entry.key] = try entry.extract()
            }
            return result
        }
        layer.tiles = try table(tiles)
        if let mask { layer.mask = try table(mask) }
        return layer
    }
}

private struct StoredDrawing: Codable {
    var version: Int
    var width: Int
    var height: Int
    var layers: [StoredLayer]
    var depth: Int?
    var profile: Data?
    var guides: [CanvasGuide]?
    var perspective: PerspectiveRuler?
    var symmetry: SymmetryRuler?
    var geometricRuler: GeometricRuler?
    var selectionChannels: [SelectionChannel]?
}

struct DrawingContents {
    var width: Int
    var height: Int
    var layers: [PaintLayer]
    var depth = 8
    var profile: Data?
    var guides: [CanvasGuide] = []
    var selectionChannels: [SelectionChannel] = []
    var perspective: PerspectiveRuler?
    var symmetry: SymmetryRuler?
    var geometricRuler: GeometricRuler?
}

enum DrawingFiles {
    static let projectType = UTType("studio.aanka.drawing") ?? UTType(exportedAs: "studio.aanka.drawing")
    static let maximumSide = 8192
    static let maximumPayload = 384 * 1024 * 1024
    private static let maximumTiles = 10000

    static func payload(for painting: Painting) throws -> Data {
        guard painting.layers.count <= 512,
              painting.layers.reduce(0, { $0 + $1.tiles.count + ($1.mask?.count ?? 0) }) <= maximumTiles else {
            throw DrawingFileError.tooLarge
        }
        let drawing = StoredDrawing(version: 2, width: painting.width, height: painting.height,
            layers: painting.layers.map(StoredLayer.init), depth: painting.depth, profile: painting.profile, guides: painting.guides,
            perspective: painting.perspective, symmetry: painting.symmetry, geometricRuler: painting.geometricRuler,
            selectionChannels: painting.selectionChannels)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let payload = try encoder.encode(drawing)
        guard payload.count <= maximumPayload else { throw DrawingFileError.tooLarge }
        return payload
    }

    static func save(_ painting: Painting,to url: URL) throws {
        let payload = try payload(for:painting)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try payload.write(to: scratch.appendingPathComponent("drawing.json"))
        let archive = scratch.appendingPathComponent("drawing.zip")
        _ = try process("/usr/bin/zip", ["-q", "-6", archive.path, "drawing.json"], directory: scratch)
        try Data(contentsOf: archive, options: .mappedIfSafe).write(to: url, options: .atomic)
    }

    static func load(_ url: URL) throws -> DrawingContents {
        let data = try process("/usr/bin/unzip", ["-p", url.path, "drawing.json"], directory: nil)
        return try contents(from:data)
    }

    static func contents(from payload: Data) throws -> DrawingContents {
        let saved: StoredDrawing
        do { saved = try JSONDecoder().decode(StoredDrawing.self, from: payload) }
        catch { throw DrawingFileError.invalid }
        let depth = saved.depth ?? 8
        guard [1, 2].contains(saved.version), [8, 16].contains(depth),
              (1...maximumSide).contains(saved.width), (1...maximumSide).contains(saved.height),
              (1...512).contains(saved.layers.count),
              saved.layers.reduce(0, { $0 + $1.tiles.count + ($1.mask?.count ?? 0) }) <= maximumTiles,
              (saved.guides ?? []).count <= 4096,
              (saved.guides ?? []).allSatisfy({ abs($0.position) <= 65536 }),
              saved.perspective?.valid != false, saved.symmetry?.valid != false, saved.geometricRuler?.valid != false,
              (saved.selectionChannels ?? []).count <= 32,
              (saved.selectionChannels ?? []).allSatisfy({
                  $0.name.count <= 150 && $0.mask.validated(width:saved.width,height:saved.height)
              }) else { throw DrawingFileError.invalid }
        if let profile = saved.profile,
           (profile.count > 8 * 1024 * 1024 || CGColorSpace(iccData: profile as CFData)?.model != .rgb) {
            throw DrawingFileError.invalid
        }
        let layers = try saved.layers.map { try $0.extract() }
        var ids: [UUID: PaintLayer] = [:]
        for layer in layers {
            guard ids.updateValue(layer, forKey: layer.id) == nil,
                  layer.tiles.values.allSatisfy({ ($0.words != nil) == (depth == 16) }),
                  (layer.mask?.values.allSatisfy { ($0.words != nil) == (depth == 16) } ?? true)
            else { throw DrawingFileError.invalid }
        }
        for layer in layers {
            var seen: Set<UUID> = [layer.id]
            var parent = layer.parent
            while let id = parent {
                guard seen.insert(id).inserted, seen.count <= 32, let group = ids[id], group.kind == .group
                else { throw DrawingFileError.invalid }
                parent = group.parent
            }
        }
        return DrawingContents(width: saved.width, height: saved.height, layers: layers, depth: depth,
                               profile: saved.profile, guides: saved.guides ?? [], selectionChannels: saved.selectionChannels ?? [],
                               perspective: saved.perspective, symmetry: saved.symmetry, geometricRuler: saved.geometricRuler)
    }

    static func png(_ painting: Painting, to url: URL, white: Bool = false) throws {
        guard let image = painting.flattenedImage(white: white,exporting:true),
              let output = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { throw DrawingFileError.image }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw DrawingFileError.image }
        try (output as Data).write(to: url, options: .atomic)
    }

    static func imageLayer(_ url: URL, maxWidth: Int = maximumSide,
                           maxHeight: Int = maximumSide, depth: Int? = nil,
                           colorSpace: CGColorSpace? = nil) throws -> (PaintLayer, Int, Int) {
        let (layer, w, h, _, _) = try decodedImage(url, maxWidth: maxWidth, maxHeight: maxHeight, depth: depth, colorSpace: colorSpace)
        return (layer, w, h)
    }

    static func decodedImage(_ url: URL, maxWidth: Int = maximumSide, maxHeight: Int = maximumSide,
                             depth: Int? = nil, colorSpace: CGColorSpace? = nil) throws -> (PaintLayer, Int, Int, Int, Data?) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let sw = properties[kCGImagePropertyPixelWidth] as? Int,
              let sh = properties[kCGImagePropertyPixelHeight] as? Int, sw > 0, sh > 0
        else { throw DrawingFileError.image }
        guard sw <= maximumSide, sh <= maximumSide else { throw DrawingFileError.tooLarge }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let image: CGImage?
        if orientation == 1 { image = CGImageSourceCreateImageAtIndex(source, 0, nil) }
        else {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: max(sw, sh)]
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        guard let image else { throw DrawingFileError.image }
        let bpc = depth ?? (image.bitsPerComponent > 8 ? 16 : 8)
        let space = colorSpace ?? (image.colorSpace?.model == .rgb ? image.colorSpace : nil) ?? paintSpace
        let width = min(image.width, maxWidth), height = min(image.height, maxHeight)
        let layer = try rasterize(image, name: url.deletingPathExtension().lastPathComponent, width: width,
                                  height: height, depth: bpc, space: space)
        return (layer, width, height, bpc, space.copyICCData() as Data?)
    }

    static func rasterize(_ image: CGImage, name: String, width: Int, height: Int, depth: Int, space: CGColorSpace) throws -> PaintLayer {
        let bytesPerSample = depth / 8
        let imageInfo = depth == 16 ? rasterInfo.union(.byteOrder16Little) : rasterInfo
        let layer = PaintLayer(name)
        for ty in 0...(height - 1) / tileSize {
            for tx in 0...(width - 1) / tileSize {
                guard let context = CGContext(data: nil, width: tileSize, height: tileSize, bitsPerComponent: depth,
                    bytesPerRow: tileSize * 4 * bytesPerSample, space: space, bitmapInfo: imageInfo.rawValue),
                    let bytes = context.data else { throw DrawingFileError.image }
                context.interpolationQuality = .none
                context.draw(image, in: CGRect(x: -tx * tileSize, y: (ty + 1) * tileSize - image.height,
                                               width: image.width, height: image.height))
                var tile: Tile
                if depth == 16 {
                    tile = Tile(words: Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt16.self), count: tileByteCount)))
                } else {
                    tile = Tile(bytes: Array(UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: UInt8.self), count: tileByteCount)))
                }
                if tile.hasAlpha { layer.tiles[TileKey(x: tx, y: ty)] = tile }
            }
        }
        guard layer.tiles.count <= maximumTiles else { throw DrawingFileError.tooLarge }
        return layer
    }

    static func process(_ executable: String,_ args: [String],directory: URL?,limit: Int = maximumPayload) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.currentDirectoryURL = directory
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        var data = Data()
        do {
            while let chunk = try output.fileHandleForReading.read(upToCount: 64 * 1024), !chunk.isEmpty {
                if data.count + chunk.count > limit { throw DrawingFileError.tooLarge }
                data.append(chunk)
            }
        } catch {
            if process.isRunning { process.terminate() }
            try? output.fileHandleForReading.close()
            process.waitUntilExit()
            throw error
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw DrawingFileError.archive }
        return data
    }
}
