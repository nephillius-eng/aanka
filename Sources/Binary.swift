import Foundation

enum BinaryError: LocalizedError {
    case corrupt, unsupported(String)
    var errorDescription: String? {
        switch self {
        case .corrupt: "The file is truncated or contains invalid data."
        case .unsupported(let details): details
        }
    }
}

struct BinaryReader {
    let data: Data
    private(set) var position = 0

    var left: Int { data.count - position }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= left else { throw BinaryError.corrupt }
        position += count
    }

    mutating func bytes(_ count: Int) throws -> Data {
        let start = position
        try skip(count)
        return data.subdata(in: start..<position)
    }

    mutating func block(_ count: Int) throws -> BinaryReader { BinaryReader(data: try bytes(count)) }

    mutating func byte() throws -> UInt8 {
        guard left >= 1 else { throw BinaryError.corrupt }
        defer { position += 1 }
        return data[position]
    }

    mutating func u16() throws -> Int {
        let high = try Int(byte())
        return try high << 8 | Int(byte())
    }
    mutating func i16() throws -> Int { try Int(Int16(bitPattern: UInt16(u16()))) }

    mutating func u32() throws -> Int {
        let high = try u16()
        return try high << 16 | u16()
    }
    mutating func i32() throws -> Int { try Int(Int32(bitPattern: UInt32(u32()))) }

    mutating func double() throws -> Double {
        let high = try UInt64(u32())
        return try Double(bitPattern: high << 32 | UInt64(u32()))
    }

    mutating func ascii(_ count: Int) throws -> String {
        guard let value = try String(data: bytes(count), encoding: .ascii) else { throw BinaryError.corrupt }
        return value
    }

    mutating func unicode() throws -> String {
        let units = try u32()
        guard units <= left / 2, units <= 65536 else { throw BinaryError.corrupt }
        let bytes = try bytes(units * 2)
        guard var value = String(data: bytes, encoding: .utf16BigEndian) else { throw BinaryError.corrupt }
        if value.last == "\0" { value.removeLast() }
        return value
    }

    mutating func packBits(rowBytes: Int, rows: Int) throws -> Data {
        let (length,overflow) = rowBytes.multipliedReportingOverflow(by:rows)
        guard rowBytes >= 0, rows >= 0, !overflow, rows <= left/2,
              length <= DrawingFiles.maximumPayload else { throw BinaryError.corrupt }
        var expanded = Data(count:length)
        var consumed = 0
        let valid = data.withUnsafeBytes { (input:UnsafeRawBufferPointer) in
            expanded.withUnsafeMutableBytes { (output:UnsafeMutableRawBufferPointer) in
                aanka_unpack_rows(input.bindMemory(to:UInt8.self).baseAddress?.advanced(by:position),
                    left,rowBytes,rows,output.bindMemory(to:UInt8.self).baseAddress,&consumed)
            }
        }
        guard valid else { throw BinaryError.corrupt }
        position += consumed
        return expanded
    }
}

struct BinaryWriter {
    var data = Data()
    mutating func byte(_ value: Int) { data.append(UInt8(truncatingIfNeeded: value)) }
    mutating func u16(_ value: Int) { byte(value >> 8); byte(value) }
    mutating func u32(_ value: Int) { u16(value >> 16); u16(value) }
    mutating func ascii(_ value: String) { data.append(contentsOf: value.utf8) }
    mutating func unicode(_ value: String) {
        u32(value.utf16.count)
        for unit in value.utf16 { u16(Int(unit)) }
    }
    mutating func block(_ bytes: Data) { u32(bytes.count); data.append(bytes) }
}
