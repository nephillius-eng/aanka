import AppKit
import SwiftUI

struct BrushSampleRequest: Equatable {
    let id: String
    let tip: BrushTip
    let design: BrushProfile
    let stamp: ImportedBrush?
    let size: Double
    let opacity: Double
    let smoothing: Double
    let pigment: Pigment
    let detailed: Bool

    static func == (a: Self,b: Self) -> Bool {
        a.id == b.id && a.tip == b.tip && a.design == b.design && a.stamp?.id == b.stamp?.id &&
        a.stamp?.spacing == b.stamp?.spacing && a.size == b.size && a.opacity == b.opacity &&
        a.smoothing == b.smoothing && a.pigment == b.pigment && a.detailed == b.detailed
    }

    var cacheKey: NSString {
        let writer = JSONEncoder()
        writer.outputFormatting = [.sortedKeys]
        let data = (try? writer.encode(design)) ?? Data()
        return "\(id)|\(tip.rawValue)|\(stamp?.id.uuidString ?? "")|\(stamp?.spacing ?? 0)|\(size)|\(opacity)|\(smoothing)|\(pigment.hex)|\(detailed)|\(data.hashValue)" as NSString
    }
}

enum BrushSampleRenderer {
    private final class Cached {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }
    private static let cache: NSCache<NSString,Cached> = {
        let cache = NSCache<NSString,Cached>()
        cache.totalCostLimit = 18 * 1024 * 1024
        return cache
    }()

    static func render(_ request: BrushSampleRequest) -> CGImage? {
        let key = request.cacheKey
        if let match = cache.object(forKey:key) { return match.image }
        let width = request.detailed ? 224 : 143
        let height = request.detailed ? 67 : 38
        let design = request.design
        let painting = Painting()
        let layer = PaintLayer("Brush Sample")
        painting.reset(width:width,height:height,layers:[layer],url:nil,clean:true)
        let y = Double(height)*0.52
        let size = request.detailed ? min(36,max(3,request.size)) : min(21,max(4,request.size*0.66))
        let testsWetMix = request.detailed && (design.engine == .watercolor || design.engine == .impasto)
        let stripe = design.engine == .smudge || design.engine == .eraser || testsWetMix
        if stripe {
            let sample = design.engine == .eraser ? 0xA49380 : 0xE76D55
            let settings = BrushSettings(tip:.ink,pigment:Pigment(UInt32(sample)),diameter:Double(height)*0.69,
                                         opacity:0.94,smoothing:0,erasing:false)
            let start = CGPoint(x:Double(width)*(testsWetMix ? 0.46 : 0.17),y:y)
            let stroke = BrushStroke(painting:painting,layer:layer,settings:settings,start:PenSample(point:start,pressure:1))
            let end = CGPoint(x:Double(width)*(testsWetMix ? 0.56 : design.engine == .eraser ? 0.83 : 0.37),y:y)
            stroke.advance(to:PenSample(point:end,pressure:1),final:true)
            stroke.finish()
            if design.engine == .smudge {
                let second = CGPoint(x:Double(width)*0.57,y:y)
                let settings = BrushSettings(tip:.ink,pigment:Pigment(0x366B92),diameter:Double(height)*0.64,
                                             opacity:0.86,smoothing:0,erasing:false)
                let swatch = BrushStroke(painting:painting,layer:layer,settings:settings,start:PenSample(point:second,pressure:1))
                swatch.advance(to:PenSample(point:CGPoint(x:Double(width)*0.76,y:y),pressure:1),final:true)
                swatch.finish()
            }
        }
        let spacing = design.engine == .smudge ? 0.20 : 0.11
        let steps = request.detailed ? 43 : 30
        let amplitude = Double(height)*0.20
        let inset = Double(request.detailed ? 22 : 13)
        func point(_ position: Int) -> PenSample {
            let t = Double(position)/Double(steps)
            let x = inset+(Double(width)-2*inset)*t
            let descender = sin(t * 2 * .pi - 0.12)
            let profile = sin(.pi*t)
            let force = max(0.06,min(1,0.10+profile*0.92))
            return PenSample(point:CGPoint(x:x,y:y-descender*amplitude),pressure:force,
                             tilt:CGVector(dx:0.21,dy:0.22*t),time:1+t*1.25)
        }
        var previewDesign = design
        if design.spacing == 0 && request.stamp == nil && !request.detailed {
            previewDesign.spacing = max(spacing,request.tip.spacing)
        }
        let stroke = BrushStroke(painting:painting,layer:layer,
            settings:BrushSettings(tip:request.tip,pigment:request.pigment,diameter:size,opacity:request.opacity,
                                   smoothing:request.smoothing,erasing:false,stamp:request.stamp,profile:previewDesign),
            start:point(0))
        for i in 1...steps { stroke.advance(to:point(i),final:i==steps) }
        stroke.finish()
        guard let image = painting.flattenedImage() else { return nil }
        cache.setObject(Cached(image),forKey:key,cost:width*height*4)
        return image
    }
}

struct BrushSampleView: View {
    let sample: BrushSampleRequest
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative:image,scale:1).resizable()
                    .interpolation(.high).scaledToFit()
            }
        }.task(id:sample) {
            let request = sample
            do { try await Task.sleep(nanoseconds:55_000_000) } catch { return }
            let worker = Task.detached(priority:.userInitiated) { BrushSampleRenderer.render(request) }
            let rendered = await worker.value
            guard !Task.isCancelled else { return }
            image = rendered
        }
        .accessibilityHidden(true)
    }
}
