import AppKit
import ImageIO

struct GrainImage: Codable, Equatable {
    let width: Int
    let height: Int
    let pixels: Data

    static func load(_ url: URL) throws -> GrainImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL,nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 512,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary),
              let grain = from(image) else { throw DrawingFileError.image }
        return grain
    }

    static func from(_ image: CGImage) -> GrainImage? {
        let scale = min(1,512/Double(max(image.width,image.height)))
        let width = max(1,Int(Double(image.width)*scale)), height = max(1,Int(Double(image.height)*scale))
        guard let imageContext = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:rasterInfo.rawValue),
            let raw = imageContext.data else { return nil }
        imageContext.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
        let bytes = raw.assumingMemoryBound(to:UInt8.self)
        var pixels = Data(count:width*height)
        for i in 0..<pixels.count {
            let luma = (54*Int(bytes[i*4])+183*Int(bytes[i*4+1])+19*Int(bytes[i*4+2]))/256
            pixels[i] = UInt8(clamping:luma+255-Int(bytes[i*4+3]))
        }
        return GrainImage(width:width,height:height,pixels:pixels)
    }

    var valid: Bool {
        (1...512).contains(width) && (1...512).contains(height) && pixels.count == width*height
    }

    func sample(x: Double,y: Double) -> Double {
        guard valid else { return 1 }
        return pixels.withUnsafeBytes { (buffer:UnsafeRawBufferPointer) in
            let native = AankaGrain(samples:buffer.bindMemory(to:UInt8.self).baseAddress,
                width:Int32(width),height:Int32(height),kind:0,scale:1,cosine:1,sine:0,contrast:0,brightness:0,inverted:false)
            return aanka_sample_grain(native,x,y)
        }
    }
}
