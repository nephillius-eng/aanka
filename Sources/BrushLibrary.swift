import AppKit

struct ImportedBrush: Identifiable, Codable {
    var id = UUID()
    let name: String
    let pack: String
    var diameter: Double
    var spacing: Double
    var angle: Double
    var sourceKey: String?
    var roundness: Double?
    var flipX: Bool?
    var flipY: Bool?
    var alternateTips: [GrainImage]?
    var design: BrushProfile?
    var presetOpacity: Double?
    var usesProceduralTip: Bool?
    let width: Int
    let height: Int
    var samples: [UInt16]

    func coverage(x: Double, y: Double) -> Double {
        let maximum = Double(max(width, height))
        let horizontal = flipX == true ? -x : x
        let vertical = flipY == true ? -y : y
        let u = (horizontal * maximum + Double(width)) / 2 - 0.5
        let v = (vertical / max(0.05, roundness ?? 1) * maximum + Double(height)) / 2 - 0.5
        guard u > -1, v > -1, u < Double(width), v < Double(height) else { return 0 }
        let ix = Int(floor(u)), iy = Int(floor(v))
        let fx = u - Double(ix), fy = v - Double(iy)
        func sample(_ x: Int, _ y: Int) -> Double {
            guard x >= 0, x < width, y >= 0, y < height else { return 0 }
            return Double(samples[y * width + x]) / 65535
        }
        return (sample(ix, iy) * (1 - fx) + sample(ix + 1, iy) * fx) * (1 - fy)
            + (sample(ix, iy + 1) * (1 - fx) + sample(ix + 1, iy + 1) * fx) * fy
    }

    var thumbnail: CGImage? {
        let limit = 48
        let scale = min(1, Double(limit) / Double(max(width, height)))
        let w = max(1, Int(Double(width) * scale)), h = max(1, Int(Double(height) * scale))
        var pixels = Data()
        for y in 0..<h {
            for x in 0..<w {
                let sample = samples[min(height - 1, Int(Double(y) / scale)) * width + min(width - 1, Int(Double(x) / scale))]
                pixels.append(255 - UInt8(sample >> 8))
            }
        }
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

enum BrushLibrary {
    private static var library: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Aanka/Brush Library.lzfse")
    }

    static func load() -> [ImportedBrush] {
        let decoder = JSONDecoder()
        let compressed = try? NSData(contentsOf:library,options:.mappedIfSafe).decompressed(using:.lzfse)
        let brushes = compressed.flatMap { try? decoder.decode([ImportedBrush].self,from:$0 as Data) }
        let legacy = library.deletingPathExtension().appendingPathExtension("json")
        let stored = brushes ?? (try? decoder.decode([ImportedBrush].self,from:Data(contentsOf:legacy))) ?? []
        return stored.filter {
            (1...2048).contains($0.width) && (1...2048).contains($0.height) && $0.samples.count == $0.width * $0.height
        }
    }

    static func newInstalledBrushes(_ incoming: [ImportedBrush],existing: [ImportedBrush]) -> [ImportedBrush] {
        var found = Set(existing.compactMap(\.sourceKey))
        return incoming.filter { brush in
            guard let key = brush.sourceKey else { return false }
            return found.insert(key).inserted
        }
    }

    static func save(_ brushes: [ImportedBrush]) throws {
        try FileManager.default.createDirectory(at: library.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(brushes) as NSData
        try (data.compressed(using:.lzfse) as Data).write(to:library,options:.atomic)
    }
}

private indirect enum DescriptorValue {
    case object([String: DescriptorValue]), list([DescriptorValue]), text(String), number(Double), flag(Bool), binary(Data), opaque

    var data: Data? { if case let .binary(value) = self { return value }; return nil }
    var string: String? { if case let .text(value) = self { return value }; return nil }
    var bool: Bool? { if case let .flag(value) = self { return value }; return nil }
    var double: Double? { if case let .number(value) = self, value.isFinite { return value }; return nil }
    var records: [[String: DescriptorValue]] {
        switch self {
        case .object(let values): [values] + values.keys.sorted().compactMap { values[$0] }.flatMap(\.records)
        case .list(let entries): entries.flatMap(\.records)
        default: []
        }
    }

    func matchingStrings(in names: Set<String>) -> [String] {
        switch self {
        case .object(let values):
            return values.keys.sorted().compactMap { key in values[key] }.flatMap { $0.matchingStrings(in: names) }
        case .list(let values): return values.flatMap { $0.matchingStrings(in: names) }
        case .text(let value): return names.contains(value) ? [value] : []
        default: return []
        }
    }

    static func id(_ reader: inout BinaryReader) throws -> String {
        let length = try reader.u32()
        guard length <= 4096 else { throw BinaryError.corrupt }
        return try reader.ascii(length == 0 ? 4 : length)
    }

    static func object(_ reader: inout BinaryReader, depth: Int) throws -> DescriptorValue {
        guard depth < 24 else { throw BinaryError.corrupt }
        _ = try reader.unicode()
        let classID = try id(&reader)
        let count = try reader.u32()
        guard count <= 8192 else { throw BinaryError.corrupt }
        var values: [String: DescriptorValue] = ["_aankaClassID": .text(classID)]
        for _ in 0..<count {
            let key = try id(&reader)
            let type = try reader.ascii(4)
            values[key] = try item(type, reader: &reader, depth: depth + 1)
        }
        return .object(values)
    }

    static func item(_ type: String, reader: inout BinaryReader, depth: Int) throws -> DescriptorValue {
        guard depth < 24 else { throw BinaryError.corrupt }
        switch type {
        case "Objc", "GlbO": return try object(&reader, depth: depth)
        case "VlLs":
            let count = try reader.u32()
            guard count <= 8192 else { throw BinaryError.corrupt }
            var values: [DescriptorValue] = []
            for _ in 0..<count {
                let kind = try reader.ascii(4)
                values.append(try item(kind, reader: &reader, depth: depth + 1))
            }
            return .list(values)
        case "TEXT": return .text(try reader.unicode())
        case "doub": return .number(try reader.double())
        case "long": return .number(try Double(reader.i32()))
        case "UntF": try reader.skip(4); return .number(try reader.double())
        case "bool": return .flag(try reader.byte() != 0)
        case "enum": _ = try id(&reader); return .text(try id(&reader))
        case "type", "GlbC", "Clss":
            _ = try reader.unicode()
            return .text(try id(&reader))
        case "obj ":
            let count = try reader.u32()
            guard count <= 2048 else { throw BinaryError.corrupt }
            for _ in 0..<count {
                let kind = try reader.ascii(4)
                _ = try reader.unicode()
                _ = try id(&reader)
                switch kind {
                case "Clss": break
                case "prop": _ = try id(&reader)
                case "Enmr": _ = try id(&reader); _ = try id(&reader)
                case "rele", "Idnt", "indx": try reader.skip(4)
                case "name": _ = try reader.unicode()
                default: throw BinaryError.unsupported("ABR reference type \(kind) is unsupported.")
                }
            }
            return .opaque
        case "comp": try reader.skip(8); return .opaque
        case "tdta":
            let count = try reader.u32()
            if count <= 2 * 1024 * 1024 { return .binary(try reader.bytes(count)) }
            try reader.skip(count)
            return .opaque
        case "alis", "Pth ":
            let count = try reader.u32()
            try reader.skip(count)
            return .opaque
        default: throw BinaryError.unsupported("ABR descriptor type \(type) is unsupported.")
        }
    }
}

enum ABRReader {
    private struct Sample {
        let id: String?
        var brush: ImportedBrush
    }

    static func load(_ url: URL) throws -> (brushes: [ImportedBrush], warnings: [String]) {
        let input = try Data(contentsOf: url, options: .mappedIfSafe)
        guard input.count <= 128 * 1024 * 1024 else { throw DrawingFileError.tooLarge }
        return try decode(input, pack: url.deletingPathExtension().lastPathComponent)
    }

    static func decode(_ data: Data, pack: String) throws -> (brushes: [ImportedBrush], warnings: [String]) {
        var reader = BinaryReader(data: data)
        let version = try reader.u16()
        let count = try reader.u16()
        var samples: [Sample] = []
        var warnings: [String] = []
        var decodedPixels = 0
        func account(_ brush: ImportedBrush) throws {
            decodedPixels += brush.width * brush.height
            guard decodedPixels <= 32 * 1024 * 1024 else { throw DrawingFileError.tooLarge }
        }
        if [1, 2].contains(version) {
            guard count <= 2048 else { throw BinaryError.corrupt }
            for index in 1...max(1, count) where count > 0 {
                let kind = try reader.u16()
                let size = try reader.u32()
                var block = try reader.block(size)
                do {
                    try block.skip(4)
                    let spacing = Double(try block.u16()) / 100
                    let defaultName = "\(pack) \(index)"
                    if kind == 1 {
                        let diameter = try block.u16()
                        let roundness = Double(try block.u16()) / 100
                        let angle = Double(try block.i16()) * .pi / 180
                        let hardness = Double(try block.u16()) / 100
                        let brush = try computed(pack: pack, name: defaultName, diameter: diameter,
                                                 roundness: roundness, angle: angle, hardness: hardness, spacing: spacing)
                        try account(brush)
                        samples.append(Sample(id: nil, brush: brush))
                    } else if kind == 2 {
                        let name = version == 2 ? try block.unicode() : defaultName
                        try block.skip(9)
                        let brush = try sampled(&block, pack: pack, name: name.isEmpty ? defaultName : name, spacing: spacing)
                        try account(brush)
                        samples.append(Sample(id: nil, brush: brush))
                    } else { warnings.append("Brush \(index) uses unsupported type \(kind).") }
                } catch DrawingFileError.tooLarge { throw DrawingFileError.tooLarge }
                catch { warnings.append("Brush \(index) could not be decoded.") }
            }
        } else if version >= 6, [1, 2].contains(count) {
            var descriptors: DescriptorValue?
            while reader.left >= 12 {
                guard try reader.ascii(4) == "8BIM" else { throw BinaryError.corrupt }
                let tag = try reader.ascii(4)
                let length = try reader.u32()
                var section = try reader.block(length)
                if tag == "samp" {
                    while section.left >= 4 {
                        guard samples.count < 2048 else { throw DrawingFileError.tooLarge }
                        let size = try section.u32()
                        var record = try section.block(size)
                        try section.skip((4 - size % 4) % 4)
                        do {
                            let nameLength = try Int(record.byte())
                            guard nameLength < (count == 1 ? 47 : 301) else { throw BinaryError.corrupt }
                            let id = try record.ascii(nameLength)
                            try record.skip((count == 1 ? 47 : 301) - nameLength - 1)
                            let brush = try sampled(&record, pack: pack, name: "\(pack) \(samples.count + 1)", spacing: 0.25)
                            try account(brush)
                        samples.append(Sample(id: id, brush: brush))
                        } catch DrawingFileError.tooLarge { throw DrawingFileError.tooLarge }
                        catch { warnings.append("A sampled tip could not be decoded.") }
                    }
                } else if tag == "desc" {
                    do {
                        guard try section.u32() == 16 else { throw BinaryError.corrupt }
                        descriptors = try DescriptorValue.object(&section, depth: 0)
                    } catch { warnings.append("Some brush settings could not be decoded. Sampled tips remain available.") }
                } else if tag == "patt", length > 0 {
                    warnings.append("Photoshop brush textures were omitted.")
                }
                let padding = (4 - length % 4) % 4
                if padding > 0, reader.left >= padding,
                   reader.data[reader.position..<(reader.position + padding)].allSatisfy({ $0 == 0 }) {
                    try reader.skip(padding)
                }
            }
            if version != 6 && version != 10 {
                warnings.append("ABR version \(version) was read using its compatible tagged record layout.")
            }
            if let descriptors, case let .object(root) = descriptors, case let .list(presets)? = root["Brsh"] {
                var used: Set<String> = []
                var withSettings: [Sample] = []
                let byID = Dictionary(samples.compactMap { sample in sample.id.map { ($0, sample.brush) } },
                                      uniquingKeysWith: { first, _ in first })
                let identifiers = Set(byID.keys)
                var approximations = 0
                var hasUnhandledSettings = false
                for preset in presets {
                    let fields = preset.records
                    func find(_ keys: String...) -> DescriptorValue? {
                        for row in fields {
                            for key in keys { if let value = row[key] { return value } }
                        }
                        return nil
                    }
                    let primary = fields.first?["Brsh"] ?? fields.first?["brush"] ?? preset
                    let primaryRecords = primary.records
                    let shape = primaryRecords.first ?? [:]
                    let classID = shape["_aankaClassID"]?.string
                    let localized = fields.first?["Nm  "]?.string ?? fields.first?["name"]?.string
                    let label = localized.map { name in
                        name.hasPrefix("$$$/") ? name.split(separator: "=", maxSplits: 1).last.map(String.init) ?? name : name
                    }
                    var id: String?
                    var brush: ImportedBrush
                    var baseDesign = BrushProfile()
                    if classID == "computedBrush", let diameter = shape["Dmtr"]?.double,
                       (1...5000).contains(diameter) {
                        let roundness = min(1,max(0.01,(shape["Rndn"]?.double ?? 100) / 100))
                        let hardness = min(1,max(0,(shape["Hrdn"]?.double ?? 100) / 100))
                        let spacing = (shape["Spcn"]?.double ?? 25) / 100
                        let angle = (shape["Angl"]?.double ?? 0).truncatingRemainder(dividingBy: 360) * .pi / 180
                        let name = label ?? "\(pack) \(withSettings.count + 1)"
                        brush = try computed(pack: pack, name: name, diameter: Int(diameter.rounded()),
                                             roundness: roundness, angle: angle, hardness: hardness, spacing: spacing)
                        try account(brush)
                    } else if ["dBrush","dTips"].contains(classID ?? ""), let diameter = shape["Dmtr"]?.double,
                              (1...5000).contains(diameter) {
                        let name = label ?? "\(pack) \(withSettings.count + 1)"
                        let spacing = (shape["Spcn"]?.double ?? 20)/100
                        let angle = (shape["Angl"]?.double ?? 0).truncatingRemainder(dividingBy:360) * .pi/180
                        var tip = try computed(pack:pack,name:name,diameter:Int(diameter.rounded()),
                                               roundness:1,angle:angle,hardness:0.9,spacing:spacing)
                        if classID == "dBrush" {
                            baseDesign = BrushProfile.standard(.bristle)
                            baseDesign.mediaDensity = brushUnit(shape["Dnst"]?.double ?? 0.5)
                            baseDesign.hardness = brushUnit(shape["stiffness"]?.double ?? 0.75)
                        } else if shape["dtipsType"]?.double == 1 {
                            let engine: StrokeEngine = name.localizedCaseInsensitiveContains("spatter") ? .spray :
                                name.localizedCaseInsensitiveContains("watercolor") ? .watercolor : .airbrush
                            baseDesign = BrushProfile.standard(engine)
                            baseDesign.sprayRate = brushUnit((shape["dtipsAirbrushSplatCount"]?.double ?? 50)/125)
                        } else {
                            baseDesign = BrushProfile.standard(name.localizedCaseInsensitiveContains("watercolor") ? .watercolor : .pixel)
                            baseDesign.grain = .paper
                            baseDesign.grainStrength = 0.38
                            if let raster = erodibleTip(shape, base:tip) { tip = raster }
                        }
                        baseDesign.spacing = tip.spacing
                        brush = tip
                        try account(brush)
                        approximations += 1
                    } else {
                        let direct = primaryRecords.compactMap { $0["sampledData"]?.string ?? $0["sampledDataId"]?.string }
                            .first(where: identifiers.contains)
                        let fallback = Set(primary.matchingStrings(in: identifiers))
                        id = direct ?? (fallback.count == 1 ? fallback.first : nil)
                        guard let chosen = id, let sampled = byID[chosen] else { continue }
                        used.insert(chosen)
                        brush = label.map { named(sampled, $0) } ?? sampled
                        if label == nil { brush.id = UUID() }
                        if let spacing = (shape["Spcn"] ?? find("Spcn", "spacing"))?.double {
                            brush.spacing = clampSpacing(spacing / 100)
                        }
                        if let angle = (shape["Angl"] ?? find("Angl", "angle"))?.double {
                            brush.angle = angle.truncatingRemainder(dividingBy: 360) * .pi / 180
                        }
                        if let diameter = (shape["Dmtr"] ?? find("Dmtr", "diameter"))?.double {
                            brush.diameter = min(300, max(1, diameter))
                        }
                        if let roundness = (shape["Rndn"] ?? find("Rndn", "roundness"))?.double {
                            brush.roundness = min(1, max(0.05, roundness / 100))
                        }
                    }
                    brush.flipX = shape["flipX"]?.bool
                    brush.flipY = shape["flipY"]?.bool
                    let applied = applyPresetDesign(fields.first ?? [:], to:baseDesign, primary:brush, samples:byID)
                    brush.design = applied.profile
                    brush.presetOpacity = applied.opacity
                    hasUnhandledSettings = hasUnhandledSettings || applied.unhandled
                    withSettings.append(Sample(id: id, brush: brush))
                }
                let omitted = presets.count - withSettings.count
                if omitted > 0 { warnings.append("\(omitted) presets use unsupported primary tips or missing samples.") }
                if !withSettings.isEmpty {
                    samples = withSettings + samples.filter { sample in sample.id.map { !used.contains($0) } ?? true }
                }
                if approximations > 0 {
                    warnings.append("\(approximations) Photoshop bristle, airbrush, or erodible presets were converted to Aanka equivalents. Tip physics differ.")
                }
                if hasUnhandledSettings {
                    warnings.append("Some Photoshop-only effects or input controllers were omitted.")
                }
            }
        } else { throw BinaryError.unsupported("ABR version \(version), revision \(count) is unsupported.") }
        guard !samples.isEmpty else { throw BinaryError.unsupported(warnings.first ?? "The pack contains no supported brushes.") }
        return (samples.map(\.brush), Array(Set(warnings)).sorted())
    }

    private static func applyPresetDesign(_ settings: [String: DescriptorValue], to base: BrushProfile,
                                          primary: ImportedBrush, samples: [String:ImportedBrush])
        -> (profile:BrushProfile, opacity:Double?, unhandled:Bool) {
        var profile = base
        profile.basicPressure = false
        var unhandled = false
        func apply(_ key: String, to target: DynamicTarget) {
            guard let descriptor = settings[key]?.records.first else { return }
            let raw = descriptor["bVTy"]?.double ?? 0
            let mode = (0...100).contains(raw) ? Int(raw) : -1
            let outerMinimum = target == .size ? settings["minimumDiameter"]?.double :
                target == .roundness ? settings["minimumRoundness"]?.double : nil
            let minimum = brushUnit((descriptor["Mnm "]?.double ?? outerMinimum ?? 0)/100)
            let jitter = brushUnit((descriptor["jitter"]?.double ?? 0)/100)
            let input: BrushInput
            switch mode {
            case 2: input = .pressure
            case 3: input = .tilt
            case 7: input = .direction
            case 0:
                if jitter == 0 { return }
                if target == .rotation {
                    profile.setControl(target, DynamicControl(input:.random,minimum:0,maximum:jitter))
                } else {
                    profile.setControl(target,DynamicControl(input:.random,minimum:1-jitter,maximum:1))
                }
                return
            default:
                unhandled = true
                return
            }
            profile.setControl(target,DynamicControl(input:input,minimum:minimum,maximum:1,jitter:jitter))
        }
        if settings["useTipDynamics"]?.bool == true {
            apply("szVr",to:.size); apply("angleDynamics",to:.rotation); apply("roundnessDynamics",to:.roundness)
        }
        if settings["usePaintDynamics"]?.bool == true {
            apply("opVr",to:.opacity); apply("prVr",to:.flow)
        }
        if settings["useScatter"]?.bool == true {
            let spread = settings["scatterDynamics"]?.records.first?["jitter"]?.double ?? 0
            profile.scatter = brushUnit(spread/100)
            profile.scatterFollowsStroke = true
            if settings["bothAxes"]?.bool != true {
                profile.scatter = 0
                profile.setControl(.scatterY,DynamicControl(input:.random,
                    minimum:brushUnit(spread/100),maximum:brushUnit(spread/100)))
            }
            if let count = settings["countDynamics"]?.records.first?["jitter"]?.double, count > 0 { unhandled = true }
        }
        if let dual = settings["dualBrush"]?.records.first, dual["useDualBrush"]?.bool == true {
            let tip = dual["Brsh"]?.records.first ?? [:]
            let size = tip["Dmtr"]?.double ?? primary.diameter
            profile.dualSize = min(1.5,max(0.1,size/max(1,primary.diameter)))
            profile.dualSpacing = min(4,max(0.1,(dual["Spcn"]?.double ?? 70)/100))
            profile.dualAngle = (tip["Angl"]?.double ?? 0).truncatingRemainder(dividingBy:360)
            profile.dualScatter = brushUnit((dual["scatterDynamics"]?.records.first?["jitter"]?.double ?? 0)/400)
            if let id = tip["sampledData"]?.string, let bitmap = samples[id] {
                profile.dualBitmap = DualBitmap(bitmap)
                profile.dual = .sampled
            } else if tip["_aankaClassID"]?.string == "computedBrush" { profile.dual = .round }
            else { unhandled = true }
            switch dual["BlnM"]?.string {
            case "Drkn": profile.dualMode = .intersect
            case "Sbtr": profile.dualMode = .subtract
            case "Mltp", nil: profile.dualMode = .multiply
            default: profile.dualMode = .multiply; unhandled = true
            }
        }
        let options = settings["toolOptions"]?.records.first ?? [:]
        if let flow = options["flow"]?.double { profile.flow = brushUnit(flow/100) }
        if options["usePressureOverridesOpacity"]?.bool == true { profile.setControl(.opacity,DynamicControl(input:.pressure)) }
        if options["usePressureOverridesSize"]?.bool == true { profile.setControl(.size,DynamicControl(input:.pressure)) }
        if ["useTexture","useColorDynamics","useWetEdges","usePattern"].contains(where:{ settings[$0]?.bool == true }) {
            unhandled = true
        }
        return (profile, options["Opct"]?.double.map { brushUnit($0/100) }, unhandled)
    }

    private static func erodibleTip(_ fields: [String: DescriptorValue], base: ImportedBrush) -> ImportedBrush? {
        guard let size = fields["dtipsGridSize"]?.double, (2...64).contains(size),
              let bytes = fields["dtipsErodibleTipHeightMap"]?.data else { return nil }
        let grid = Int(size)
        guard bytes.count == grid*grid*4 else { return nil }
        let height: [Double] = bytes.withUnsafeBytes { (data:UnsafeRawBufferPointer) in
            (0..<(grid*grid)).map { index in
                let word = data.loadUnaligned(fromByteOffset:index*4,as:UInt32.self)
                return brushUnit(Double(Float(bitPattern:UInt32(littleEndian:word))))
            }
        }
        let shape = fields["Shp "]?.double ?? 0
        let count = 48
        var samples: [UInt16] = []
        for y in 0..<count {
            for x in 0..<count {
                let dx = (Double(x)+0.5)/Double(count)*2-1
                let dy = (Double(y)+0.5)/Double(count)*2-1
                let contact: Double
                if shape == 3 { contact = max(abs(dx),abs(dy)) }
                else if shape == 4 { contact = max(-dy,abs(dx)*1.72+dy*0.73) }
                else { contact = hypot(dx,dy) }
                let gx = min(grid-1,x*grid/count), gy = min(grid-1,y*grid/count)
                let pressure = 0.35+height[gy*grid+gx]*0.65
                samples.append(UInt16((brushUnit((1-contact)*25) * pressure * 65535).rounded()))
            }
        }
        return ImportedBrush(name:base.name,pack:base.pack,diameter:base.diameter,spacing:base.spacing,
                             angle:base.angle,width:count,height:count,samples:samples)
    }

    private static func named(_ brush: ImportedBrush, _ name: String) -> ImportedBrush {
        ImportedBrush(name: name, pack: brush.pack, diameter: brush.diameter, spacing: brush.spacing,
                      angle: brush.angle, roundness: brush.roundness, width: brush.width,
                      height: brush.height, samples: brush.samples)
    }

    private static func clampSpacing(_ value: Double) -> Double { min(5, max(0.01, value)) }

    private static func sampled(_ reader: inout BinaryReader, pack: String, name: String,
                                spacing: Double) throws -> ImportedBrush {
        let top = try reader.i32(), left = try reader.i32()
        let bottom = try reader.i32(), right = try reader.i32()
        let depth = try reader.u16(), compression = try reader.byte()
        let width = right - left, height = bottom - top
        guard (1...2048).contains(width), (1...2048).contains(height), [8, 16].contains(depth), compression <= 1
        else { throw BinaryError.corrupt }
        let rowBytes = width * (depth / 8)
        let decoded = try compression == 0 ? reader.bytes(rowBytes * height) : reader.packBits(rowBytes: rowBytes, rows: height)
        let samples = depth == 8 ? decoded.map { UInt16($0) * 257 } : stride(from: 0, to: decoded.count, by: 2).map {
            UInt16(decoded[$0]) | UInt16(decoded[$0 + 1]) << 8
        }
        return ImportedBrush(name: name, pack: pack, diameter: min(300, Double(max(width, height))), spacing: clampSpacing(spacing),
                             angle: 0, width: width, height: height, samples: samples)
    }

    private static func computed(pack: String, name: String, diameter: Int, roundness: Double,
                                 angle: Double, hardness: Double, spacing: Double) throws -> ImportedBrush {
        guard (1...5000).contains(diameter), roundness <= 1, hardness <= 1 else { throw BinaryError.corrupt }
        let side = min(256, max(16, diameter)), radius = Double(side) / 2
        let aspect = max(0.01, roundness)
        let samples = (0..<(side * side)).map { index -> UInt16 in
            let x = (Double(index % side) + 0.5 - radius) / radius
            let y = (Double(index / side) + 0.5 - radius) / radius / aspect
            let d = hypot(x, y)
            return UInt16((min(1, max(0, (1 - d) / max(0.01, 1 - hardness))) * 65535).rounded())
        }
        return ImportedBrush(name: name, pack: pack, diameter: Double(min(300, diameter)), spacing: clampSpacing(spacing),
                             angle: angle, width: side, height: side, samples: samples)
    }
}
