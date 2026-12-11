import Foundation
import zlib

// The embedded material wraps SQLite pages in a C2F container. Only plaintext
// table cells and their overflow pages are needed to read the stored pixel planes.
enum CSPMaterial {
    private static let blockName = "BlockDataBeginChunk"
    private static let materialLimit = 32*1024*1024

    static func decode(_ input: Data,asGrain: Bool) throws -> GrainImage {
        let data = try database(from:input)
        var best: (GrainImage,Int)?
        for pageSize in [1024,4096,2048,512,8192] where data.count.isMultiple(of:pageSize) && data.count >= 2*pageSize {
            for page in stride(from:pageSize,to:data.count-pageSize+1,by:pageSize) where data[page] == 13 {
                let count = integer(data,page+3,width:2)
                guard count > 0,count <= (pageSize-8)/2 else { continue }
                for cell in 0..<count {
                    let offset = integer(data,page+8+cell*2,width:2)
                    guard offset >= 8+count*2,offset < pageSize,
                          let payload = try? readCell(data,page:page,offset:offset,pageSize:pageSize),
                          let fields = try? blobs(payload),
                          let attributes = fields.first(where:isAttributes),
                          let blocks = fields.first(where:{ hasBlock($0,at:0) }),
                          let decoded = try? pixels(attributes,blocks:blocks,asGrain:asGrain) else { continue }
                    if let best, best.1 >= decoded.1 { continue }
                    best = decoded
                }
            }
        }
        guard let best else { throw BinaryError.corrupt }
        return best.0
    }

    private static func database(from input: Data) throws -> Data {
        guard input.count <= materialLimit,
              input.starts(with:[137,67,50,70,13,10,26,10]) else { throw BinaryError.corrupt }
        var data = Data()
        var cursor = 8
        while cursor+12 <= input.count {
            let count = integer(input,cursor,width:4,littleEndian:true)
            guard count <= input.count-cursor-12 else { throw BinaryError.corrupt }
            let code = String(decoding:input[(cursor+4)..<(cursor+8)],as:UTF8.self)
            let start = cursor+8
            cursor += count+12
            guard code == "dATA",count >= 2 else { continue }
            if input[start] == 0 {
                data.append(contentsOf:input[(start+2)..<(start+count)])
            } else {
                guard count >= 10 else { throw BinaryError.corrupt }
                data.append(Data(repeating:0,count:count-10))
            }
        }
        guard data.count >= 1024 else { throw BinaryError.corrupt }
        return data
    }

    private static func readCell(_ data: Data,page: Int,offset: Int,pageSize: Int) throws -> Data {
        let stop = page+pageSize
        var cursor = page+offset
        let length = try varint(data,&cursor,limit:stop)
        _ = try varint(data,&cursor,limit:stop)
        guard length > 0,length <= data.count,length <= materialLimit else { throw BinaryError.corrupt }
        let maximumLocal = pageSize-35
        let minimumLocal = ((pageSize-12)*32)/255-23
        let proposed = minimumLocal+(length-minimumLocal)%(pageSize-4)
        let local = length <= maximumLocal ? length : proposed <= maximumLocal ? proposed : minimumLocal
        guard cursor+local <= stop else { throw BinaryError.corrupt }
        var payload = data.subdata(in:cursor..<(cursor+local))
        guard payload.count < length else { return payload }
        guard cursor+local+4 <= stop else { throw BinaryError.corrupt }
        var next = integer(data,cursor+local,width:4), visited = Set<Int>()
        while payload.count < length {
            guard next > 0,next <= data.count/pageSize,visited.insert(next).inserted else { throw BinaryError.corrupt }
            let start = (next-1)*pageSize
            let bytes = min(pageSize-4,length-payload.count)
            payload.append(contentsOf:data[(start+4)..<(start+4+bytes)])
            next = integer(data,start,width:4)
        }
        return payload
    }

    private static func blobs(_ record: Data) throws -> [Data] {
        var header = 0
        let start = try varint(record,&header,limit:record.count)
        guard start >= header,start <= min(1024,record.count) else { throw BinaryError.corrupt }
        var offset = start
        var result: [Data] = []
        let widths = [0,1,2,3,4,6,8,8,0,0]
        while header < start {
            let type = try varint(record,&header,limit:start)
            guard type < 10 || type >= 12 else { throw BinaryError.corrupt }
            let size = type < 10 ? widths[type] : (type-12)/2
            guard size <= record.count-offset else { throw BinaryError.corrupt }
            if type >= 12,type.isMultiple(of:2) { result.append(record.subdata(in:offset..<(offset+size))) }
            offset += size
        }
        return result
    }

    private static func isAttributes(_ data: Data) -> Bool {
        data.count >= 54 && integer(data,0,width:4) == 16 &&
            String(data:data[20..<38],encoding:.utf16BigEndian) == "Parameter"
    }

    private static func hasBlock(_ data: Data,at start: Int) -> Bool {
        let end = start+8+blockName.count*2
        return end <= data.count && integer(data,start+4,width:4) == blockName.count &&
            String(data:data[(start+8)..<end],encoding:.utf16BigEndian) == blockName
    }

    private static func pixels(_ attributes: Data,blocks: Data,asGrain: Bool) throws -> (GrainImage,Int) {
        let width = integer(attributes,38,width:4), height = integer(attributes,42,width:4)
        let across = integer(attributes,46,width:4), down = integer(attributes,50,width:4)
        guard (1...4096).contains(width),(1...4096).contains(height),
              across == (width+255)/256,down == (height+255)/256 else { throw BinaryError.corrupt }
        let limit = asGrain ? 512 : 2048
        let ratio = min(1,Double(limit)/Double(max(width,height)))
        let w = max(1,Int(Double(width)*ratio)), h = max(1,Int(Double(height)*ratio))
        var output = Data(repeating:255,count:w*h)
        var i = 0, found = Set<Int>()
        var unpacked = [UInt8](repeating:0,count:256*256*5)
        while hasBlock(blocks,at:i) {
            let length = integer(blocks,i,width:4), header = i+8+blockName.count*2
            guard length >= header-i+20,length <= blocks.count-i else { throw BinaryError.corrupt }
            let next = i+length
            i = next
            guard integer(blocks,header+16,width:4) != 0 else { continue }
            guard header+28 <= next else { throw BinaryError.corrupt }
            let index = integer(blocks,header,width:4)
            let bw = integer(blocks,header+8,width:4), bh = integer(blocks,header+12,width:4)
            let count = integer(blocks,header+24,width:4,littleEndian:true)
            guard index < across*down,(1...256).contains(bw),(1...256).contains(bh),
                  (1...(max(1,next-header-28))).contains(count),header+28+count <= next else { throw BinaryError.corrupt }
            var written = UInt(unpacked.count)
            let status = unpacked.withUnsafeMutableBufferPointer { dest in
                blocks.withUnsafeBytes { src in
                    uncompress(dest.baseAddress,&written,src.bindMemory(to:UInt8.self).baseAddress!+header+28,UInt(count))
                }
            }
            guard status == Z_OK else { throw BinaryError.corrupt }
            let area = bw*bh
            guard [area*5,area*2,area,area/4].contains(Int(written)),written > 0 else { throw BinaryError.corrupt }
            let left = index%across*256, top = index/across*256
            let right = min(left+bw,width), bottom = min(top+bh,height)
            let x0 = Int(ceil(Double(left)*ratio)), y0 = Int(ceil(Double(top)*ratio))
            let x1 = min(w,Int(ceil(Double(right)*ratio))), y1 = min(h,Int(ceil(Double(bottom)*ratio)))
            guard x0 < x1,y0 < y1 else { continue }
            found.insert(index)
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let sx = min(bw-1,max(0,Int(Double(x)/ratio)-left))
                    let sy = min(bh-1,max(0,Int(Double(y)/ratio)-top))
                    let p = sy*bw+sx
                    let alpha: Int
                    let level: Int
                    switch Int(written) {
                    case area*5:
                        alpha = Int(unpacked[p])
                        let color = area+p*4
                        level = (54*Int(unpacked[color+2])+183*Int(unpacked[color+1])+19*Int(unpacked[color]))/256
                    case area*2: alpha = Int(unpacked[p]); level = Int(unpacked[area+p])
                    case area: alpha = Int(unpacked[p]); level = 0
                    default:
                        let shift = 7-p%8
                        alpha = Int((unpacked[p/8]>>shift)&1)*255
                        level = Int((unpacked[area/8+p/8]>>shift)&1)*255
                    }
                    output[y*w+x] = UInt8(255-(255-level)*alpha/255)
                }
            }
        }
        guard !found.isEmpty else { throw BinaryError.corrupt }
        return (GrainImage(width:w,height:h,pixels:output),found.count)
    }

    private static func integer(_ data: Data,_ start: Int,width: Int,littleEndian: Bool = false) -> Int {
        var result = 0
        for offset in 0..<width {
            let source = littleEndian ? start+width-1-offset : start+offset
            result = (result<<8)|Int(data[source])
        }
        return result
    }

    private static func varint(_ data: Data,_ at: inout Int,limit: Int) throws -> Int {
        var value: UInt64 = 0
        for index in 0..<9 {
            guard at < limit else { throw BinaryError.corrupt }
            let byte = data[at]
            at += 1
            value = index == 8 ? (value<<8)|UInt64(byte) : (value<<7)|UInt64(byte&127)
            if byte < 128 || index == 8 {
                guard let decoded = Int(exactly:value) else { throw BinaryError.corrupt }
                return decoded
            }
        }
        throw BinaryError.corrupt
    }
}
