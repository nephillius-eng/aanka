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
        let xi = Int(floor(x)), yi = Int(floor(y))
        let fx = x-Double(xi), fy = y-Double(yi)
        func at(_ x: Int,_ y: Int) -> Double {
            let column = (x % width+width) % width, row = (y % height+height) % height
            return Double(pixels[row*width+column])/255
        }
        return (at(xi,yi)*(1-fx)+at(xi+1,yi)*fx)*(1-fy) +
            (at(xi,yi+1)*(1-fx)+at(xi+1,yi+1)*fx)*fy
    }
}

func paperNoise(_ x: Double,_ y: Double) -> Double {
    let ix = Int(floor(x)), iy = Int(floor(y))
    let fx = x-Double(ix), fy = y-Double(iy)
    let u = fx*fx*(3-2*fx), v = fy*fy*(3-2*fy)
    func at(_ x: Int,_ y: Int) -> Double {
        brushNoise(UInt64(bitPattern:Int64(x)&*73856093 ^ Int64(y)&*19349663))
    }
    return (at(ix,iy)*(1-u)+at(ix+1,iy)*u)*(1-v) +
        (at(ix,iy+1)*(1-u)+at(ix+1,iy+1)*u)*v
}
