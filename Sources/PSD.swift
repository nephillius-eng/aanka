import AppKit
import ImageIO

private struct PSDMask: Codable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int
    var enabled: Bool
    var relative: Bool
    var outside: Int

    enum CodingKeys: String, CodingKey { case x, y, width, height, enabled, relative; case outside = "default" }
}

private struct PSDLayer: Codable {
    var name: String
    var kind: LayerKind
    var parent: Int
    var x: Int
    var y: Int
    var width: Int
    var height: Int
    var visible: Bool
    var locked: Bool
    var clipped: Bool
    var opacity: Double
    var blend: String
    var label: String
    var mask: PSDMask?
}

private struct PSDManifest: Codable {
    var width: Int
    var height: Int
    var depth: Int
    var layers: [PSDLayer]
    var warnings: [String]?
}

enum PSDCodec {
    static var installed: Bool {
        guard #available(macOS 15, *) else { return false }
        return FileManager.default.isExecutableFile(atPath: runtime.path)
    }

    private static var runtime: URL {
        resources.appendingPathComponent("PSD/Python/bin/python3.14")
    }

    private static var resources: URL { Bundle.main.resourceURL ?? Bundle.main.bundleURL }

    private static func workingDirectory<T>(_ operation: (URL) throws -> T) throws -> T {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Aanka-PSD-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        return try operation(directory)
    }

    private static func bridge(_ operation: String, file: URL, directory: URL) throws {
        guard installed else {
            throw BinaryError.unsupported("The layered Photoshop codec requires macOS 15 or later and the bundled PSD runtime.")
        }
        let process = Process()
        process.executableURL = runtime
        process.arguments = ["-I", "-B", resources.appendingPathComponent("PSD/psd_bridge.py").path,
                             operation, file.path, directory.path]
        process.standardOutput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardError = pipe
        try process.run()
        let errors = try? pipe.fileHandleForReading.readToEnd()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let explanation = errors.flatMap { String(data: $0, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw BinaryError.unsupported(explanation.isEmpty ? "Aanka could not process this PSD." : String(explanation.prefix(650)))
        }
    }

    static func read(_ url: URL) throws -> (DrawingContents, [String]) {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let layout = try PSDAudit(data)
        guard layout.mode == 3, [8, 16].contains(layout.depth) else {
            throw BinaryError.unsupported("Aanka edits 8-bit and 16-bit RGB PSD files. This file uses a different color mode or bit depth.")
        }
        guard (1...DrawingFiles.maximumSide).contains(layout.width),
              (1...DrawingFiles.maximumSide).contains(layout.height) else { throw DrawingFileError.tooLarge }
        var warnings = try layout.warnings()
        if !warnings.isEmpty {
            // The preflight is actionable before the external codec decompresses anything.
            return (DrawingContents(width: layout.width, height: layout.height, layers: [], depth: layout.depth), warnings)
        }
        return try workingDirectory { directory in
            try bridge("read", file: url, directory: directory)
            let manifest = try JSONDecoder().decode(PSDManifest.self, from: Data(contentsOf: directory.appendingPathComponent("layers.json")))
            guard manifest.width == layout.width, manifest.height == layout.height, manifest.depth == layout.depth,
                  manifest.layers.count <= 512 else { throw BinaryError.corrupt }
            warnings += manifest.warnings ?? []
            if !warnings.isEmpty {
                return (DrawingContents(width: layout.width, height: layout.height, layers: [], depth: layout.depth), warnings)
            }
            let profileData = try? Data(contentsOf: directory.appendingPathComponent("profile.icc"))
            let profile = profileData.flatMap { CGColorSpace(iccData: $0 as CFData)?.model == .rgb ? $0 : nil }
            if profile == nil && profileData != nil { warnings.append("The embedded ICC profile is unsupported.") }
            var layers: [PaintLayer] = []
            for (index, item) in manifest.layers.enumerated() {
                guard item.name.count <= 1024, (0...1).contains(item.opacity), abs(item.x) <= 65536, abs(item.y) <= 65536,
                      let blend = LayerBlend(psdKey: item.blend) else { throw BinaryError.corrupt }
                let layer = PaintLayer(item.name, kind: item.kind)
                if item.parent != -1 {
                    guard layers.indices.contains(item.parent), layers[item.parent].kind == .group else { throw BinaryError.corrupt }
                    layer.parent = layers[item.parent].id
                }
                layer.offset = CGPoint(x: item.x, y: item.y)
                layer.locked = item.locked; layer.visible = item.visible
                layer.clipped = item.clipped; layer.blend = blend; layer.opacity = item.opacity
                layer.label = LayerLabel(rawValue: item.label) ?? .none
                if item.width > 0 && item.height > 0 {
                    layer.pixelFrame = CGRect(x: 0, y: 0, width: item.width, height: item.height)
                    let raster = try Data(contentsOf: directory.appendingPathComponent("\(index).rgba"), options: .mappedIfSafe)
                    layer.tiles = try importPixels(raster, x: 0, y: 0, width: item.width, height: item.height,
                                                   depth: layout.depth, maskDefault: nil)
                }
                if let mask = item.mask {
                    let defaultLevel = UInt16(clamping: mask.outside * 257)
                    layer.maskDefault = defaultLevel; layer.maskEnabled = mask.enabled
                    layer.maskLinked = mask.relative
                    if mask.width > 0 && mask.height > 0 {
                        layer.maskFrame = CGRect(x: mask.x, y: mask.y, width: mask.width, height: mask.height)
                        let data = try Data(contentsOf: directory.appendingPathComponent("\(index).mask"), options: .mappedIfSafe)
                        layer.mask = try importPixels(data, x: mask.x, y: mask.y, width: mask.width, height: mask.height,
                                                      depth: layout.depth, maskDefault: defaultLevel)
                    } else { layer.mask = [:] }
                }
                layers.append(layer)
            }
            if layers.isEmpty { warnings.append("This PSD contains no editable pixel layers.") }
            return (DrawingContents(width: manifest.width, height: manifest.height,
                layers: layers, depth: layout.depth, profile: profile), warnings)
        }
    }

    private static func importPixels(_ data: Data, x: Int, y: Int, width: Int, height: Int,
                                     depth: Int, maskDefault: UInt16?) throws -> [TileKey: Tile] {
        let channels = maskDefault == nil ? 4 : 1
        let stride = depth / 8
        guard (1...8192).contains(width), (1...8192).contains(height),
              abs(x) <= 65536, abs(y) <= 65536,
              data.count == width * height * channels * stride else { throw BinaryError.corrupt }
        let start = tileAddress(x, y).key, end = tileAddress(x + width - 1, y + height - 1).key
        var table: [TileKey: Tile] = [:]
        try data.withUnsafeBytes { raw in
            func sample(_ index: Int) -> UInt16 {
                if stride == 1 { return UInt16(raw[index]) * 257 }
                return raw.loadUnaligned(fromByteOffset: index * 2, as: UInt16.self)
            }
            for ty in start.y...end.y {
                for tx in start.x...end.x {
                    guard table.count < 10000 else { throw DrawingFileError.tooLarge }
                    var tile = Tile(depth: depth)
                    var straight = Data(repeating: 0, count: tileByteCount * stride)
                    var hasContent = false
                    straight.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
                        for tyLocal in 0..<tileSize {
                            for txLocal in 0..<tileSize {
                                let sx = tx * tileSize + txLocal - x, sy = ty * tileSize + tyLocal - y
                                let pixel = (tyLocal * tileSize + txLocal) * 4
                                guard sx >= 0, sy >= 0, sx < width, sy < height else {
                                    if let maskDefault { tile.put(SIMD4(0, 0, 0, maskDefault), at: pixel) }
                                    continue
                                }
                                let position = (sy * width + sx) * channels
                                if let maskDefault {
                                    let value = sample(position)
                                    tile.put(SIMD4(0, 0, 0, value), at: pixel)
                                    hasContent = hasContent || value != maskDefault
                                } else {
                                    let r = sample(position), g = sample(position + 1), b = sample(position + 2), a = sample(position + 3)
                                    let rgba = [r, g, b, a]
                                    for channel in 0..<4 {
                                        if stride == 1 { output[pixel + channel] = UInt8(rgba[channel] / 257) }
                                        else { output.storeBytes(of: rgba[channel], toByteOffset: (pixel + channel) * 2, as: UInt16.self) }
                                    }
                                    func premultiply(_ component: UInt16) -> UInt16 {
                                        UInt16((UInt32(component) * UInt32(a) + 32767) / 65535)
                                    }
                                    tile.put(SIMD4(premultiply(r), premultiply(g), premultiply(b), a), at: pixel)
                                    hasContent = hasContent || r != 0 || g != 0 || b != 0 || a != 0
                                }
                            }
                        }
                    }
                    if hasContent {
                        if maskDefault == nil { tile.sourceChannels = straight }
                        table[TileKey(x: tx, y: ty)] = tile
                    }
                }
            }
        }
        return table
    }

    private static func occupied(_ tiles: [TileKey: Tile], frame: CGRect?, mask: UInt16? = nil) -> CGRect {
        var minX = frame.map { Int($0.minX) } ?? Int.max
        var minY = frame.map { Int($0.minY) } ?? Int.max
        var maxX = frame.map { Int($0.maxX) } ?? Int.min
        var maxY = frame.map { Int($0.maxY) } ?? Int.min
        for (key, tile) in tiles where frame?.contains(key.rect) != true {
            for y in 0..<tileSize {
                for x in 0..<tileSize {
                    let index = (y * tileSize + x) * 4
                    let found: Bool
                    if let mask { found = tile.channel(index + 3) != mask }
                    else { found = tile.channel(index + 3) != 0 }
                    guard found else { continue }
                    let px = key.x * tileSize + x, py = key.y * tileSize + y
                    minX = min(minX, px); minY = min(minY, py)
                    maxX = max(maxX, px + 1); maxY = max(maxY, py + 1)
                }
            }
        }
        return maxX > minX && maxY > minY ? CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY) : .zero
    }

    static func write(_ painting: Painting, to url: URL) throws {
        guard !painting.layers.contains(where:{ $0.kind == .adjustment || $0.kind == .fill }) else {
            throw BinaryError.unsupported("Render live fill and adjustment layers into a flattened PSD copy first.")
        }
        try workingDirectory { directory in
            var rows: [PSDLayer] = []
            var pixels = 0
            func append(_ layers: [PaintLayer], parent: Int) throws {
                for layer in layers {
                    let index = rows.count
                    guard index < 512 else { throw DrawingFileError.tooLarge }
                    let offset = painting.absoluteOffset(layer)
                    let topLeft = CGPoint(x: offset.x.rounded(), y: offset.y.rounded())
                    var tiles = layer.tiles
                    if (layer.kind == .vector || layer.kind == .text), let bounds = painting.contentBounds(layer) {
                        let local = bounds.offsetBy(dx: -offset.x, dy: -offset.y).integral
                        let first = tileAddress(Int(local.minX), Int(local.minY)).key
                        let last = tileAddress(Int(local.maxX), Int(local.maxY)).key
                        guard local.width <= 8192, local.height <= 8192 else { throw DrawingFileError.tooLarge }
                        for y in first.y...last.y {
                            for x in first.x...last.x {
                                let key = TileKey(x: x, y: y)
                                if let tile = TileCompositor(painting: painting, key: key).rasterized(layer), tile.hasAlpha { tiles[key] = tile }
                            }
                        }
                    }
                    let bounds: CGRect = layer.kind == .group ? .zero : occupied(tiles, frame: layer.pixelFrame)
                    pixels += Int(bounds.width * bounds.height)
                    guard pixels <= 128 * 1024 * 1024,
                          bounds.width <= 8192, bounds.height <= 8192 else { throw DrawingFileError.tooLarge }
                    var row = PSDLayer(name: String(layer.name.prefix(255)), kind: layer.kind == .group ? .group : .raster,
                        parent: parent, x: layer.kind == .group ? 0 : Int(topLeft.x + bounds.minX),
                        y: layer.kind == .group ? 0 : Int(topLeft.y + bounds.minY),
                        width: Int(bounds.width), height: Int(bounds.height), visible: layer.visible && !layer.draftLayer, locked: layer.locked,
                        clipped: layer.clipped, opacity: layer.opacity, blend: layer.blend.psdKey, label: layer.label.rawValue)
                    if !bounds.isEmpty {
                        try exportPixels(tiles, bounds: bounds, depth: painting.depth, maskDefault: nil)
                            .write(to: directory.appendingPathComponent("\(index).rgba"))
                    }
                    let vectorMask = painting.rasterizedVectorMask(layer)
                    if let mask = vectorMask ?? layer.mask {
                        let outside: UInt16 = vectorMask == nil ? layer.maskDefault : 0
                        let rect = occupied(mask, frame: vectorMask == nil ? layer.maskFrame : nil, mask: outside)
                        pixels += Int(rect.width * rect.height)
                        guard pixels <= 128 * 1024 * 1024, rect.width <= 8192, rect.height <= 8192 else { throw DrawingFileError.tooLarge }
                        row.mask = PSDMask(x: Int(topLeft.x + rect.minX) - row.x, y: Int(topLeft.y + rect.minY) - row.y,
                                            width: Int(rect.width), height: Int(rect.height), enabled: layer.maskEnabled,
                                            relative: layer.maskLinked, outside: Int((UInt32(outside) + 128) / 257))
                        if !rect.isEmpty {
                            try exportPixels(mask, bounds: rect, depth: painting.depth, maskDefault: outside)
                                .write(to: directory.appendingPathComponent("\(index).mask"))
                        }
                    }
                    rows.append(row)
                    if layer.kind == .group { try append(painting.children(of: layer.id), parent: index) }
                }
            }
            try append(painting.children(of: nil), parent: -1)
            if let profile = painting.profile { try profile.write(to: directory.appendingPathComponent("profile.icc")) }
            let manifest = PSDManifest(width: painting.width, height: painting.height, depth: painting.depth, layers: rows)
            try JSONEncoder().encode(manifest).write(to: directory.appendingPathComponent("layers.json"))
            let stage = directory.appendingPathComponent("editable.psd")
            try bridge("write", file: stage, directory: directory)
            try installComposite(stage: stage, destination: url, painting: painting)
        }
    }

    private static func exportPixels(_ tiles: [TileKey: Tile], bounds: CGRect, depth: Int, maskDefault: UInt16?) -> Data {
        let width = Int(bounds.width), height = Int(bounds.height)
        let channels = maskDefault == nil ? 4 : 1
        let stride = depth / 8
        var data = Data(repeating: 0, count: width * height * channels * stride)
        data.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
            func put(_ value: UInt16, _ index: Int) {
                if stride == 1 { output[index] = UInt8((UInt32(value) + 128) / 257) }
                else { output.storeBytes(of: value, toByteOffset: index * 2, as: UInt16.self) }
            }
            for y in 0..<height {
                for x in 0..<width {
                    let address = tileAddress(Int(bounds.minX) + x, Int(bounds.minY) + y)
                    let position = (y * width + x) * channels
                    let tile = tiles[address.key]
                    if let maskDefault { put(tile?.channel(address.index + 3) ?? maskDefault, position) }
                    else if let tile {
                        if let straight = tile.sourceChannels {
                            let start = address.index * stride
                            straight.withUnsafeBytes { source in
                                output.baseAddress!.advanced(by: position * stride).copyMemory(
                                    from: source.baseAddress!.advanced(by: start), byteCount: 4 * stride)
                            }
                            continue
                        }
                        let alpha = tile.channel(address.index + 3)
                        guard alpha > 0 else { continue }
                        for channel in 0..<3 {
                            put(unpremultiply(tile.channel(address.index + channel), alpha: alpha), position + channel)
                        }
                        put(alpha, position + 3)
                    }
                }
            }
        }
        return data
    }

    private static func unpremultiply(_ value: UInt16, alpha: UInt16) -> UInt16 {
        guard alpha > 0 else { return 0 }
        return UInt16(clamping: (UInt32(value) * 65535 + UInt32(alpha) / 2) / UInt32(alpha))
    }

    private static func installComposite(stage: URL, destination: URL, painting: Painting) throws {
        let original = try Data(contentsOf: stage, options: .mappedIfSafe)
        let layout = try PSDAudit(original)
        guard let image = painting.flattenedImage(exporting:true), let provider = image.dataProvider?.data,
              let merged = CFDataGetBytePtr(provider) else { throw DrawingFileError.image }
        var output = original.prefix(layout.compositeOffset)
        let depth = painting.depth
        let count = painting.width * painting.height
        output[12] = 0
        output[13] = 4
        // A negative layer count tells Photoshop that the merged image carries transparency.
        for layerCountPosition in layout.layerCountPositions {
            let unsigned = UInt16(output[layerCountPosition]) << 8 | UInt16(output[layerCountPosition + 1])
            let count = Int(Int16(bitPattern: unsigned))
            if count > 0 {
                let marker = UInt16(bitPattern: Int16(-count))
                output[layerCountPosition] = UInt8(marker >> 8)
                output[layerCountPosition + 1] = UInt8(truncatingIfNeeded: marker)
            }
        }
        output.append(contentsOf: [0, 0])
        for channel in 0..<4 {
            var plane = Data(repeating: 0, count: count * (depth / 8))
            plane.withUnsafeMutableBytes { (plane: UnsafeMutableRawBufferPointer) in
                if depth == 16 {
                    let wide = UnsafeRawPointer(merged).assumingMemoryBound(to: UInt16.self)
                    for i in 0..<count {
                        let alpha = wide[i * 4 + 3]
                        let value = channel == 3 ? alpha : UInt16(clamping: Int(wide[i * 4 + channel]) + 65535 - Int(alpha))
                        plane[i * 2] = UInt8(value >> 8); plane[i * 2 + 1] = UInt8(truncatingIfNeeded: value)
                    }
                } else {
                    for i in 0..<count {
                        let alpha = merged[i * 4 + 3]
                        plane[i] = channel == 3 ? alpha : UInt8(clamping: Int(merged[i * 4 + channel]) + 255 - Int(alpha))
                    }
                }
            }
            output.append(plane)
        }
        try output.write(to: destination, options: .atomic)
    }
}

private struct PSDAudit {
    let data: Data
    let width: Int
    let height: Int
    let depth: Int
    let mode: Int
    let layerDataOffset: Int
    let compositeOffset: Int
    var layerCountPositions: [Int] = []

    init(_ data: Data) throws {
        self.data = data
        var reader = BinaryReader(data: data)
        guard try reader.ascii(4) == "8BPS" else { throw BinaryError.corrupt }
        guard try reader.u16() == 1 else { throw BinaryError.unsupported("Open a PSD document instead of a large-document PSB.") }
        try reader.skip(8)
        height = try reader.u32(); width = try reader.u32()
        depth = try reader.u16(); mode = try reader.u16()
        for _ in 0..<2 { let size = try reader.u32(); try reader.skip(size) }
        let layerLength = try reader.u32()
        layerDataOffset = reader.position
        guard layerLength <= reader.left else { throw BinaryError.corrupt }
        compositeOffset = reader.position + layerLength
        layerCountPositions = try sections().map(\.1)
    }

    private func sections() throws -> [(BinaryReader, Int)] {
        var container = BinaryReader(data: data.subdata(in: layerDataOffset..<compositeOffset))
        if container.left == 0 { return [] }
        let length = try container.u32()
        var sections: [(BinaryReader, Int)] = []
        if length >= 2 { sections.append((try container.block(length), layerDataOffset + 4)) }
        else { try container.skip(length) }
        if container.left >= 4 { let global = try container.u32(); try container.skip(global) }
        while container.left >= 12 {
            guard ["8BIM", "8B64"].contains(try container.ascii(4)) else { break }
            let key = try container.ascii(4)
            let size = try container.u32()
            let position = layerDataOffset + container.position
            let block = try container.block(size)
            if ["Layr", "Lr16", "Lr32"].contains(key), size >= 2 { sections.append((block, position)) }
            let padding = (4 - size % 4) % 4
            if padding <= container.left { try container.skip(padding) }
        }
        return sections
    }

    func warnings() throws -> [String] {
        let unsupported: [String: String] = [
            "TySh": "Editable Photoshop text", "tySh": "Legacy Photoshop text", "SoLd": "Smart objects", "SoLE": "Smart objects",
            "PlLd": "Placed objects", "lrFX": "Layer effects", "lfx2": "Layer effects", "lmfx": "Layer effects",
            "vmsk": "Vector masks", "vsms": "Vector masks", "vscg": "Vector shapes", "SoCo": "Solid-color fill layers",
            "GdFl": "Gradient fill layers", "PtFl": "Pattern fill layers", "levl": "Levels adjustments",
            "curv": "Curves adjustments", "hue2": "Hue and saturation adjustments", "brit": "Brightness and contrast adjustments",
            "nvrt": "Invert adjustments", "blwh": "Black and white adjustments", "expA": "Exposure adjustments", "selc": "Selective color adjustments",
            "artb": "Artboards", "artd": "Artboards", "artg": "Artboards", "shmd": "Layer metadata"
        ]
        var warnings = Set<String>()
        var totalArea = 0
        let all = try sections()
        for (var section, _) in all {
            let count = abs(try section.i16())
            guard count <= 1024 else { throw DrawingFileError.tooLarge }
            for _ in 0..<count {
                let top = try section.i32(), left = try section.i32()
                let bottom = try section.i32(), right = try section.i32()
                let w = right - left, h = bottom - top
                guard (0...8192).contains(w), (0...8192).contains(h) else { throw DrawingFileError.tooLarge }
                totalArea += w * h
                guard totalArea <= 256 * 1024 * 1024 else { throw DrawingFileError.tooLarge }
                let channels = try section.u16()
                guard channels <= 64 else { throw BinaryError.corrupt }
                try section.skip(channels * 6)
                guard try section.ascii(4) == "8BIM" else { throw BinaryError.corrupt }
                let blend = try section.ascii(4)
                if LayerBlend(psdKey: blend) == nil { warnings.insert("Unknown blend mode “\(blend)”") }
                try section.skip(4)
                let extraLength = try section.u32()
                var extra = try section.block(extraLength)
                for _ in 0..<2 { let count = try extra.u32(); try extra.skip(count) }
                let name = try Int(extra.byte())
                try extra.skip(name + (4 - (name + 1) % 4) % 4)
                var hasFill = false
                var divider = false
                while extra.left >= 12 {
                    guard ["8BIM", "8B64"].contains(try extra.ascii(4)) else { break }
                    let tag = try extra.ascii(4)
                    let size = try extra.u32()
                    if tag == "iOpa", size > 0 {
                        var item = try extra.block(size)
                        hasFill = try item.byte() != 255
                    } else if ["lsct", "lsdk"].contains(tag), size >= 4 {
                        var item = try extra.block(size)
                        divider = try item.u32() == 3
                    } else {
                        if let feature = unsupported[tag], tag != "shmd" { warnings.insert(feature) }
                        try extra.skip(size)
                    }
                    if size % 2 != 0 && extra.left > 0 { try extra.skip(1) }
                }
                if hasFill && !divider { warnings.insert("Photoshop Fill opacity") }
            }
        }
        return warnings.sorted()
    }
}
