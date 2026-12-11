import AppKit
import ImageIO
import SQLite3

enum SUTReader {
    static func load(_ url: URL, installed: InstalledClipStudio? = nil, downloaded: Bool = false) throws -> (brushes: [ImportedBrush], warnings: [String]) {
        let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size > 0, size <= 128*1024*1024 else { throw DrawingFileError.tooLarge }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(url.path,&database,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOFOLLOW,nil) == SQLITE_OK,
              let database else { throw BinaryError.corrupt }
        sqlite3_limit(database,SQLITE_LIMIT_LENGTH,32*1024*1024)
        sqlite3_exec(database,"PRAGMA trusted_schema=OFF; PRAGMA query_only=ON",nil,nil,nil)
        let nodeTable = downloaded ? "ToolVariantNode" : "Node"
        let variantTable = downloaded ? "ToolVariant" : "Variant"
        let sql = installed == nil ? "SELECT NodeName,NodeVariantID FROM Node WHERE NodeVariantID > 0 LIMIT 129" :
            """
            SELECT NodeName,NodeVariantID,hex(NodeUuid) AS StableID,NodeOutputOp
            FROM \(nodeTable) WHERE NodeVariantID > 0 AND NodeOutputOp IN (10,11,12)
            AND COALESCE(NodeHidden,0) = 0 ORDER BY _PW_ID LIMIT 1025
            """
        let nodes = try rows(database,sql)
        let maximum = installed == nil ? 128 : 1024
        guard (1...maximum).contains(nodes.count) else { throw BinaryError.unsupported("No supported brush entries were found.") }
        let pack = installed == nil ? url.deletingPathExtension().lastPathComponent : "Clip Studio Paint"
        var brushes: [ImportedBrush] = []
        var warnings: [String] = []
        for node in nodes {
            let name = String((node["NodeName"]?.text ?? pack).prefix(256))
            guard let variant = node["NodeVariantID"]?.integer,
                  let settings = try rows(database,"SELECT * FROM \(variantTable) WHERE VariantID = ? LIMIT 1",parameter:.integer(variant)).first else {
                warnings.append("\(name): brush settings are missing.")
                continue
            }
            do {
                var result = try brush(settings,name:name,pack:pack,database:database,installed:installed,
                                       eraser:node["NodeOutputOp"]?.integer == 12)
                result.0.sourceKey = node["StableID"]?.text.flatMap { $0.isEmpty ? nil : "clip-studio/" + $0 }
                brushes.append(result.0)
                warnings += result.1.map { "\(name): " + $0 }
            } catch {
                warnings.append("\(name): " + error.localizedDescription)
            }
        }
        return (brushes,warnings)
    }

    private enum Value {
        case integer(Int64), number(Double), textValue(String), bytes(Data)
        var integer: Int64? { if case .integer(let value) = self { return value }; return nil }
        var number: Double? {
            switch self {
            case .integer(let value): return Double(value)
            case .number(let value): return value.isFinite ? value : nil
            default: return nil
            }
        }
        var text: String? { if case .textValue(let value) = self { return value }; return nil }
        var data: Data? { if case .bytes(let value) = self { return value }; return nil }
    }

    private static func rows(_ db: OpaquePointer,_ sql: String,parameter: Value? = nil) throws -> [[String:Value]] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db,sql,-1,&statement,nil) == SQLITE_OK, let statement else { throw BinaryError.corrupt }
        if let parameter {
            switch parameter {
            case .integer(let id): sqlite3_bind_int64(statement,1,id)
            case .textValue(let path):
                _ = path.withCString { sqlite3_bind_text(statement,1,$0,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
            default: throw BinaryError.corrupt
            }
        }
        var result: [[String:Value]] = []
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            var row: [String:Value] = [:]
            for i in 0..<sqlite3_column_count(statement) {
                let name = String(cString:sqlite3_column_name(statement,i))
                switch sqlite3_column_type(statement,i) {
                case SQLITE_INTEGER: row[name] = .integer(sqlite3_column_int64(statement,i))
                case SQLITE_FLOAT: row[name] = .number(sqlite3_column_double(statement,i))
                case SQLITE_TEXT:
                    if let address = sqlite3_column_text(statement,i) { row[name] = .textValue(String(cString:address)) }
                case SQLITE_BLOB:
                    if let address = sqlite3_column_blob(statement,i) {
                        row[name] = .bytes(Data(bytes:address,count:Int(sqlite3_column_bytes(statement,i))))
                    }
                default: break
                }
            }
            result.append(row)
            step = sqlite3_step(statement)
        }
        guard step == SQLITE_DONE else { throw BinaryError.corrupt }
        return result
    }

    private static func brush(_ columns: [String:Value],name: String,pack: String,database: OpaquePointer,
                              installed: InstalledClipStudio?,eraser: Bool) throws -> (ImportedBrush,[String]) {
        func number(_ names: String...,fallback: Double) -> Double {
            names.compactMap { columns[$0]?.number }.first ?? fallback
        }
        func flag(_ key: String) -> Bool { columns[key]?.number == 1 }
        var warnings: [String] = []
        var design = eraser ? BrushProfile.standard(.eraser) : BrushProfile()
        let size = min(300,max(1,number("BrushSize",fallback:20)))
        let opacity = max(0.01,brushUnit(number("PaintOpacity","Opacity",fallback:100)/100))
        let interval = number("BrushInterval",fallback:16)
        let autoInterval = number("BrushAutoIntervalType",fallback:0)
        let spacing: Double
        switch autoInterval {
        case 1: spacing = 0.25
        case 2: spacing = 0.10
        case 3: spacing = 0.04
        default: spacing = max(0.01,min(1.5,interval/100))
        }
        let smoothing = brushUnit(number("BrushCorrect","Stabilization",fallback:24)/100)
        design.quickSettings = BrushQuickSettings(diameter:size,opacity:opacity,smoothing:smoothing)
        design.edge = number("AntiAlias",fallback:2) == 0 ? .crisp : number("AntiAlias",fallback:2) >= 3 ? .smooth : .standard
        if flag("BrushAdjustVelocity") { design.stabilizerSpeed = .responsive }
        if flag("BrushUseRevision") { design.postCorrection = brushUnit(number("BrushRevision",fallback:0)/20) }
        design.roundness = max(0.08,brushUnit(number("BrushThickness",fallback:100)/100))
        design.angle = number("BrushRotation",fallback:0).truncatingRemainder(dividingBy:360)
        if abs(design.angle) > 180 { design.angle += design.angle > 0 ? -360 : 360 }
        design.hardness = brushUnit(number("BrushHardness","Hardness",fallback:100)/100)
        design.dabDensity = brushUnit(number("BrushDensity",fallback:100)/100)
        design.compensateDabDensity = flag("BrushAdjustFlowByInterval")
        design.buildUp = !flag("BrushBlendPatternByDarken") && design.compensateDabDensity == true
        design.flow = brushUnit(number("BrushFlow",fallback:100)/100)
        design.startTaper = brushUnit(number("BrushInLength",fallback:0)/100)
        design.endTaper = brushUnit(number("BrushOutLength",fallback:0)/100)
        design.basicPressure = false
        let effectors: [(String,DynamicTarget)] = [
            ("BrushSizeEffector",.size),("BrushOpacityEffector",.opacity),("PaintOpacityEffector",.opacity),
            ("BrushDensityEffector",.dabDensity),("BrushFlowEffector",.flow),("BrushThicknessEffector",.roundness),
            ("BrushIntervalEffector",.spacing),("TextureDensityEffector",.texture)
        ]
        for (key,target) in effectors {
            guard let blob = columns[key]?.data else { continue }
            do {
                if let (control, multiple) = try effector(blob) {
                    design.setControl(target,control)
                    if multiple { warnings.append("The \(target.rawValue.lowercased()) curve uses its primary input.") }
                }
            } catch {
                warnings.append("The \(target.rawValue.lowercased()) dynamics use an unsupported controller.")
            }
        }
        let rotation = columns["BrushRotationEffector"]?.integer
        if rotation == 64 { design.setControl(.rotation,DynamicControl(input:.direction)) }
        else if rotation == 128 { design.setControl(.rotation,DynamicControl(input:.random)) }
        else if rotation == 16 { design.setControl(.rotation,DynamicControl(input:.tilt)) }

        let tipReferences = try columns["BrushPatternImageArray"]?.data.map(references) ?? []
        var tip: GrainImage?
        var extraTips: [GrainImage] = []
        if flag("BrushUsePatternImage") || (columns["BrushUsePatternImage"] == nil && !tipReferences.isEmpty) {
            if !tipReferences.isEmpty {
                for reference in tipReferences {
                    guard let decoded = try material(database,path:reference,role:"Brush tip",warnings:&warnings,installed:installed) else { continue }
                    if tip == nil { tip = decoded } else { extraTips.append(decoded) }
                }
                if extraTips.count + 1 < tipReferences.count { warnings.append("Some tip materials were unavailable.") }
            } else if columns["BrushPatternImageArray"] == nil {
                tip = try material(database,path:nil,role:"Brush tip",warnings:&warnings,installed:installed)
            }
            guard tip != nil else {
                throw BinaryError.unsupported("The embedded tip could not be read. This brush was skipped.")
            }
            if tipReferences.count > 1 {
                if number("BrushPatternOrderType2","BrushPatternOrderType",fallback:0) != 0 {
                    warnings.append("Additional tips use Aanka’s sequential order.")
                }
            }
        }
        if let blob = columns["TextureImage"]?.data, let path = try references(blob).first {
            do {
                design.grainImage = try material(database,path:path,role:"Grain",warnings:&warnings,asGrain:true,installed:installed)
                if design.grainImage == nil { warnings.append("The referenced grain is unavailable.") }
                design.grainInverted = flag("TextureReverseDensity")
                design.grainStrength = brushUnit(number("TextureDensity",fallback:45)/100)
                design.grainScale = min(5,max(0.2,number("TextureScale2","TextureScale",fallback:100)/100))
                var rotation = number("TextureRotate",fallback:0).truncatingRemainder(dividingBy:360)
                if abs(rotation)>180 { rotation += rotation>0 ? -360 : 360 }
                design.grainAngle = rotation
                design.grainContrast = min(1,max(-1,number("TextureContrast",fallback:0)/100))
                design.grainBrightness = min(1,max(-1,number("TextureBrightness",fallback:0)/100))
                let composite = number("TextureCompositeMode",fallback:0)
                if composite == 1 { design.grainMode = .subtract }
                if composite != 0 && composite != 1 { warnings.append("The grain uses Aanka’s Multiply blend mode.") }
            } catch { warnings.append("The grain image could not be read.") }
        }
        if flag("UseDualBrush") {
            design.dual = .round
            design.dualSize = max(0.1,min(1.5,number("DualSize",fallback:50)/100))
            design.dualAngle = number("DualRotation",fallback:0).truncatingRemainder(dividingBy:360)
            let secondary = number("DualInterval",fallback:10)
            design.dualSpacing = min(4,max(0.1,(secondary/100)/spacing))
            if flag("DualUsePatternImage"), let blob = columns["DualPatternImageArray"]?.data,
               let path = try? references(blob).first,
               let mask = try? material(database,path:path,role:"Secondary tip",warnings:&warnings,installed:installed) {
                design.dualBitmap = DualBitmap(ImportedBrush(name:name,pack:pack,diameter:size,spacing:spacing,angle:0,
                    width:mask.width,height:mask.height,samples:mask.pixels.map { UInt16(255-$0)*257 }))
                design.dual = .sampled
            }
            warnings.append("The dual tip uses Aanka’s masking and spacing rules.")
        }
        if flag("BrushUseSpray") || flag("BrushUseWaterColor") {
            warnings.append("Clip Studio spray and paint mixing require native setup in Aanka.")
        }
        if autoInterval != 0 { warnings.append("Clip Studio’s automatic gap has been mapped to an Aanka spacing value.") }
        let samples = tip?.pixels.map { UInt16(255-$0)*257 } ?? [UInt16.max]
        return (ImportedBrush(name:name,pack:pack,diameter:size,spacing:spacing,angle:0,
            alternateTips:extraTips.isEmpty ? nil : extraTips,design:design,presetOpacity:opacity,usesProceduralTip:tip == nil,width:tip?.width ?? 1,height:tip?.height ?? 1,
            samples:samples),warnings)
    }

    private static func references(_ data: Data) throws -> [String] {
        var reader = BinaryReader(data:data)
        let start = try reader.u32(), count = try reader.u32()
        guard (8...data.count).contains(start), count <= 64 else { throw BinaryError.corrupt }
        try reader.skip(start-8)
        return try (0..<count).map { _ in
            let length = try reader.u32()
            guard length >= 8 else { throw BinaryError.corrupt }
            var entry = try reader.block(length-4)
            let size = try entry.u32()
            guard size > 0, size <= 8192, size.isMultiple(of:2),
                  let path = try String(data:entry.bytes(size),encoding:.utf16LittleEndian) else { throw BinaryError.corrupt }
            return path.trimmingCharacters(in:.controlCharacters)
        }
    }

    private static func effector(_ blob: Data) throws -> (DynamicControl,Bool)? {
        var reader = BinaryReader(data:blob)
        let header = try reader.u32()
        guard [44,48].contains(header),blob.count >= header else { throw BinaryError.corrupt }
        try reader.skip(4)
        let mode = try reader.u32()
        let inputs: [(Int,BrushInput)] = [(16,.pressure),(32,.tilt),(64,.velocity),(128,.random)]
        guard mode != 0 else { return nil }
        let indices = inputs.indices.filter { mode & inputs[$0].0 != 0 }
        guard let index = indices.first else { throw BinaryError.corrupt }
        let minima = try (0..<4).map { _ in try reader.i32() }
        try reader.skip(4)
        let pressureOffset = try reader.u32(), speedOffset = try reader.u32()
        var control = DynamicControl(input:inputs[index].1,minimum:brushUnit(Double(minima[index])/100))
        let offset: Int
        if header == 48 {
            offset = blob.count > header && index == 0 ? header : 0
        } else {
            offset = index == 0 ? (blob.count > header ? header : pressureOffset) : index == 2 ? speedOffset : 0
        }
        if offset > 0 {
            var curve = BinaryReader(data:blob)
            try curve.skip(offset)
            guard try curve.u32() == 12 else { throw BinaryError.corrupt }
            let count = try curve.u32()
            guard (2...16).contains(count), try curve.u32() == 16 else { throw BinaryError.corrupt }
            var points: [CurvePoint] = []
            for _ in 0..<count {
                let x = try curve.double(), y = try curve.double()
                guard (0...1).contains(x), (0...1).contains(y), points.last.map({ $0.x < x }) ?? true else {
                    throw BinaryError.corrupt
                }
                points.append(CurvePoint(x:x,y:y))
            }
            if points[0].x > 0 { points.insert(CurvePoint(x:0,y:points[0].y),at:0) }
            if let end = points.last, end.x < 1 { points.append(CurvePoint(x:1,y:end.y)) }
            guard points.count <= 16 else { throw BinaryError.corrupt }
            control.curve.customPoints = points
        }
        return (control,indices.count > 1)
    }

    private static func material(_ db: OpaquePointer,path: String?,role: String,warnings: inout [String],asGrain: Bool = false,installed: InstalledClipStudio?) throws -> GrainImage? {
        if let installed { return path.flatMap { installed.material($0,asGrain:asGrain) } }
        let query = path == nil ? "SELECT FileData FROM MaterialFile LIMIT 1"
            : "SELECT FileData FROM MaterialFile WHERE OriginalPath = ? LIMIT 1"
        guard let bytes = try rows(db,query,parameter:path.map(Value.textValue)).first?["FileData"]?.data else { return nil }
        let png = Data([137,80,78,71,13,10,26,10])
        if bytes.starts(with:png) { return image(bytes) }
        var position = 0
        var thumbnail: GrainImage?
        while position+512 <= bytes.count {
            let name = String(decoding:bytes[position..<(position+100)].prefix(while:{ $0 != 0 }),as:UTF8.self)
            let number = String(decoding:bytes[(position+124)..<(position+136)],as:UTF8.self)
                .trimmingCharacters(in:.controlCharacters.union(.whitespaces))
            guard let size = Int(number,radix:8), size >= 0, size <= bytes.count-position-512 else { break }
            let start = position+512
            if name.lowercased().hasSuffix(".layer"),
               let decoded = try? CSPMaterial.decode(bytes.subdata(in:start..<(start+size)),asGrain:asGrain) {
                return decoded
            }
            if name.lowercased().hasSuffix(".png"), bytes[start..<(start+size)].starts(with:png),
               let decoded = image(bytes.subdata(in:start..<(start+size))) {
                if !name.lowercased().contains("thumbnail") { return decoded }
                thumbnail = decoded
            }
            position = start+(size+511)/512*512
        }
        if thumbnail != nil { warnings.append(role + " uses its embedded preview; the full-resolution Clip Studio material was unavailable.") }
        return thumbnail
    }

    private static func image(_ data: Data) -> GrainImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:512
              ] as CFDictionary) else { return nil }
        return GrainImage.from(cgImage)
    }
}
