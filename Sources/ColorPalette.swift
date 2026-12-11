import AppKit

struct ColorPalette: Identifiable, Codable, Equatable {
    struct Swatch: Codable, Equatable {
        var hex: String
        var name: String
        var pigment: Pigment? { StudioColor.parseHex(hex) }

        init(_ pigment: Pigment,name: String = "") {
            hex = pigment.hex
            self.name = name
        }
    }

    var id = UUID()
    var name: String
    var swatches: [Swatch]

    var valid: Bool {
        !name.isEmpty && name.utf16.count <= 256 && swatches.count <= 4096 &&
            swatches.allSatisfy { $0.name.utf16.count <= 512 && $0.pigment != nil }
    }

    static func load() -> [ColorPalette] {
        if let data = UserDefaults.standard.data(forKey:"aanka.palettes.v1"),
           let stored = try? JSONDecoder().decode([Self].self,from:data), !stored.isEmpty,
           stored.count <= 128, Set(stored.map(\.id)).count == stored.count, stored.allSatisfy(\.valid) {
            return stored
        }
        let original = ColorBook.read("swatches") ?? ColorBook.defaults.map(Pigment.init)
        return [Self(name:"My Swatches",swatches:original.map { Swatch($0) })]
    }

    static func save(_ palettes: [ColorPalette]) {
        if let data = try? JSONEncoder().encode(palettes) {
            UserDefaults.standard.set(data,forKey:"aanka.palettes.v1")
        }
    }
}

enum PaletteFormat: String, CaseIterable {
    case gpl, aco, ase

    var title: String { rawValue.uppercased() }

    struct Imported {
        var palette: ColorPalette
        var omitted = 0
        var converted = 0
        var flattenedGroups = false
    }

    private static func safeName(_ value: String) -> String {
        let line = value.components(separatedBy:.newlines).joined(separator:" ")
        return line.replacingOccurrences(of:"\0",with:"").trimmingCharacters(in:.whitespaces)
    }

    func decode(_ data: Data,filename: String) throws -> Imported {
        guard data.count <= 4*1024*1024 else { throw DrawingFileError.tooLarge }
        let filename = Self.safeName(filename)
        let name = filename.isEmpty ? "Imported Palette" : String(filename.prefix(128))
        let result: Imported
        switch self {
        case .gpl: result = try Self.readGPL(data,name:name)
        case .aco: result = try Self.readACO(data,name:name)
        case .ase: result = try Self.readASE(data,name:name)
        }
        guard result.palette.valid else { throw BinaryError.corrupt }
        return result
    }

    private static func readGPL(_ data: Data,name: String) throws -> Imported {
        guard let string = String(data:data,encoding:.utf8) else { throw BinaryError.corrupt }
        let lines = string.components(separatedBy:.newlines)
        guard lines.first == "GIMP Palette" else { throw BinaryError.corrupt }
        var result = ColorPalette(name:name,swatches:[])
        for line in lines.dropFirst() {
            let cleaned = line.trimmingCharacters(in:.whitespaces)
            if cleaned.isEmpty || cleaned.hasPrefix("#") { continue }
            if result.swatches.isEmpty && cleaned.hasPrefix("Name:") {
                let value = safeName(String(cleaned.dropFirst(5)))
                if !value.isEmpty { result.name = value }
                continue
            }
            if result.swatches.isEmpty && cleaned.hasPrefix("Columns:") { continue }
            let parts = cleaned.split(maxSplits:3,whereSeparator:{ $0.isWhitespace })
            let channels = parts.prefix(3).compactMap { UInt8($0) }
            guard channels.count == 3 else { throw BinaryError.corrupt }
            guard result.swatches.count < 4096 else { throw DrawingFileError.tooLarge }
            let pigment = StudioColor.rgb(channels.map { Double($0)/255 })
            result.swatches.append(.init(pigment,name:parts.count==4 ? safeName(String(parts[3])) : ""))
        }
        return Imported(palette:result)
    }

    private static func readACO(_ data: Data,name: String) throws -> Imported {
        var reader = BinaryReader(data:data)
        func readSection() throws -> (version:Int,result:Imported) {
            let version = try reader.u16()
            guard version == 1 || version == 2 else { throw BinaryError.unsupported("Unsupported ACO version.") }
            let count = try reader.u16()
            guard count <= 4096 else { throw DrawingFileError.tooLarge }
            var result = Imported(palette:ColorPalette(name:name,swatches:[]))
            for _ in 0..<count {
                let space = try reader.u16()
                let words = try (0..<4).map { _ in try reader.u16() }
                let label = version == 2 ? try reader.unicode() : ""
                let unit = words.map { Double($0)/65535 }
                let pigment: Pigment?
                switch space {
                case 0: pigment = StudioColor.rgb(Array(unit.prefix(3)))
                case 1: pigment = StudioColor(hue:unit[0],saturation:unit[1],value:unit[2]).pigment
                case 2: pigment = convertCMYK(unit.map { 1-$0 })
                case 7:
                    let signed = words.map { Double(Int16(bitPattern:UInt16($0)))/100 }
                    pigment = convertLab([Double(words[0])/100,signed[1],signed[2]])
                case 8: pigment = gray(Double(words[0])/10000)
                default: pigment = nil
                }
                if let pigment {
                    result.palette.swatches.append(.init(pigment,name:safeName(label)))
                    if space == 2 || space == 7 { result.converted += 1 }
                } else { result.omitted += 1 }
            }
            return (version,result)
        }
        let initial = try readSection()
        if reader.left == 0 { return initial.result }
        guard initial.version == 1 else { throw BinaryError.corrupt }
        let named = try readSection()
        guard named.version == 2, reader.left == 0 else { throw BinaryError.corrupt }
        return named.result
    }

    private static func readASE(_ data: Data,name: String) throws -> Imported {
        var reader = BinaryReader(data:data)
        guard try reader.ascii(4) == "ASEF", try reader.u16() == 1, try reader.u16() == 0 else {
            throw BinaryError.unsupported("Unsupported ASE version.")
        }
        let count = try reader.u32()
        guard count <= 8192 else { throw DrawingFileError.tooLarge }
        var result = Imported(palette:ColorPalette(name:name,swatches:[]))
        var nesting = 0
        var topGroups = 0
        var ungroupedColors = false
        var groupName: String?
        for _ in 0..<count {
            let type = try reader.u16()
            var block = try reader.block(reader.u32())
            if type == 0xC001 {
                let title = try aseName(&block)
                if nesting == 0 {
                    topGroups += 1
                    if topGroups == 1 && !title.isEmpty { groupName = title }
                } else { result.flattenedGroups = true }
                nesting += 1
                continue
            }
            if type == 0xC002 {
                guard nesting > 0 else { throw BinaryError.corrupt }
                nesting -= 1
                continue
            }
            guard type == 1 else { result.omitted += 1; continue }
            if nesting == 0 { ungroupedColors = true }
            let title = try aseName(&block)
            let model = try block.ascii(4)
            let size: Int
            switch model {
            case "RGB ","LAB ": size = 3
            case "CMYK": size = 4
            case "GRAY": size = 1
            default: result.omitted += 1; continue
            }
            let values = try (0..<size).map { _ in Double(Float(bitPattern:UInt32(try block.u32()))) }
            let kind = try block.u16()
            guard values.allSatisfy(\.isFinite), kind <= 2, block.left == 0 else { throw BinaryError.corrupt }
            let pigment: Pigment?
            switch model {
            case "RGB ": pigment = StudioColor.rgb(values)
            case "GRAY": pigment = gray(values[0])
            case "CMYK": pigment = convertCMYK(values)
            default: pigment = convertLab([values[0]*100,values[1],values[2]])
            }
            if let pigment {
                guard result.palette.swatches.count < 4096 else { throw DrawingFileError.tooLarge }
                result.palette.swatches.append(.init(pigment,name:title))
                if model == "CMYK" || model == "LAB " || kind == 1 { result.converted += 1 }
            } else { result.omitted += 1 }
        }
        guard nesting == 0 && reader.left == 0 else { throw BinaryError.corrupt }
        result.flattenedGroups = result.flattenedGroups || topGroups > 1 || (topGroups == 1 && ungroupedColors)
        if topGroups == 1 && !ungroupedColors, let groupName { result.palette.name = groupName }
        return result
    }

    private static func gray(_ value: Double) -> Pigment { StudioColor.rgb([value,value,value]) }

    private static func convertCMYK(_ values: [Double]) -> Pigment? {
        convert(values.map(brushUnit),from:CGColorSpace(name:CGColorSpace.genericCMYK))
    }

    private static func convertLab(_ values: [Double]) -> Pigment? {
        let space = CGColorSpace(labWhitePoint:[0.96422,1,0.82521],blackPoint:nil,range:[-128,127,-128,127])
        return convert([max(0,min(100,values[0])),max(-128,min(127,values[1])),max(-128,min(127,values[2]))],from:space)
    }

    private static func convert(_ values: [Double],from space: CGColorSpace?) -> Pigment? {
        guard let space, let color = CGColor(colorSpace:space,components:(values+[1]).map { CGFloat($0) }),
              let converted = color.converted(to:paintSpace,intent:.relativeColorimetric,options:nil),
              let components = converted.components, components.count >= 3 else { return nil }
        return StudioColor.rgb(components.prefix(3).map(Double.init))
    }

    private static func aseName(_ reader: inout BinaryReader) throws -> String {
        let count = try reader.u16()
        guard count > 0, count <= 1024,
              let name = String(data:try reader.bytes(count*2),encoding:.utf16BigEndian), name.last == "\0" else {
            throw BinaryError.corrupt
        }
        return safeName(String(name.dropLast()))
    }

    func encode(_ palette: ColorPalette) throws -> Data {
        guard palette.valid else { throw BinaryError.corrupt }
        let entries = palette.swatches.compactMap { swatch in
            swatch.pigment.map { (color:$0,name:Self.safeName(swatch.name)) }
        }
        switch self {
        case .gpl:
            var lines = ["GIMP Palette","Name: "+Self.safeName(palette.name),"Columns: 8","#"]
            lines += entries.map { "\($0.color.red) \($0.color.green) \($0.color.blue)\($0.name.isEmpty ? "" : " "+$0.name)" }
            return Data((lines.joined(separator:"\n")+"\n").utf8)
        case .aco:
            var writer = BinaryWriter()
            for version in [1,2] {
                writer.u16(version); writer.u16(entries.count)
                for (color,name) in entries {
                    writer.u16(0)
                    for value in [color.red,color.green,color.blue] { writer.u16(Int(value)*257) }
                    writer.u16(0)
                    if version == 2 { writer.unicode(name+"\0") }
                }
            }
            return writer.data
        case .ase:
            var writer = BinaryWriter()
            writer.ascii("ASEF"); writer.u16(1); writer.u16(0); writer.u32(entries.count+2)
            func name(_ value: String,_ writer: inout BinaryWriter) {
                writer.u16(value.utf16.count+1)
                for unit in value.utf16 { writer.u16(Int(unit)) }
                writer.u16(0)
            }
            var group = BinaryWriter()
            name(Self.safeName(palette.name),&group)
            writer.u16(0xC001); writer.block(group.data)
            for entry in entries {
                var color = BinaryWriter()
                name(entry.name,&color)
                color.ascii("RGB ")
                for value in [entry.color.red,entry.color.green,entry.color.blue] {
                    color.u32(Int((Float(value)/255).bitPattern))
                }
                color.u16(2)
                writer.u16(1); writer.block(color.data)
            }
            writer.u16(0xC002); writer.u32(0)
            return writer.data
        }
    }
}
