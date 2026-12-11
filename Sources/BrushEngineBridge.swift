import Foundation
import CoreGraphics

extension DabFootprint {
    func nativeDab(for engine: StrokeEngine, inverse: CGAffineTransform) -> AankaDab {
        let style: Int32
        switch engine {
        case .eraser, .smudge: style = AANKA_DAB_ROUND
        case .pencil: style = AANKA_DAB_SQUARE
        case .pixel:
            switch tip {
            case .ink: style = AANKA_DAB_ROUND
            case .wash: style = AANKA_DAB_WASH
            case .marker: style = AANKA_DAB_MARKER
            case .pencil: style = AANKA_DAB_PENCIL
            }
        case .bristle: style = AANKA_DAB_BRISTLE
        case .airbrush: style = AANKA_DAB_AIRBRUSH
        case .watercolor: style = AANKA_DAB_WATERCOLOR
        case .sketch: style = AANKA_DAB_SKETCH
        case .hatching: style = AANKA_DAB_HATCHING
        case .spray: style = AANKA_DAB_SPRAY
        case .impasto: style = AANKA_DAB_IMPASTO
        }
        let edge: Int32
        switch profile.edge ?? .standard {
        case .crisp: edge = AANKA_DAB_CRISP
        case .standard: edge = AANKA_DAB_STANDARD
        case .smooth: edge = AANKA_DAB_SMOOTH
        }
        return AankaDab(center:AankaPoint(x:center.x,y:center.y),radius:radius,
            cosine:cosine,sine:sine,roundness:roundness,hardness:feather,edge:edge,style:style,
            inverse:AankaAffine(a:inverse.a,b:inverse.b,c:inverse.c,d:inverse.d,tx:inverse.tx,ty:inverse.ty))
    }

    func withNativeShape(_ body: (AankaBrushTip,AankaDabEffects) -> Void) {
        let points = (particles.isEmpty ? bristles : particles).map {
            AankaDabParticle(center:AankaPoint(x:$0.0.x,y:$0.0.y),width:$0.1)
        }
        let links = connections.map { AankaPoint(x:$0.x,y:$0.y) }
        let angle = profile.hatchAngle * .pi/180
        points.withUnsafeBufferPointer { particles in
            links.withUnsafeBufferPointer { links in
                let effects = AankaDabEffects(particles:particles.baseAddress,particle_count:particles.count,
                    links:links.baseAddress,link_count:links.count,water:brushUnit(profile.waterSettings.water),
                    edge_darkening:brushUnit(profile.waterSettings.edgeDarkening),ridge:brushUnit(profile.impastoSettings.ridges),
                    hatch_sine:sin(angle),hatch_cosine:cos(angle),hatch_interval:max(2,radius*(0.42-0.31*brushUnit(profile.mediaDensity))))
                readNativeTip { body($0,effects) }
            }
        }
    }

    func withNativeTexture(origin: CGPoint,strength: Double,granulation: Double,usesPaper: Bool,
                           _ body: (AankaDabTexture) -> Void) {
        let grainKind: Int32
        switch profile.grain {
        case .none: grainKind = 0
        case .paper: grainKind = AANKA_GRAIN_PAPER
        case .canvas: grainKind = AANKA_GRAIN_CANVAS
        case .stipple: grainKind = AANKA_GRAIN_STIPPLE
        }
        let dualKind: Int32
        switch profile.dual {
        case .none: dualKind = 0
        case .round: dualKind = AANKA_SECONDARY_ROUND
        case .square: dualKind = AANKA_SECONDARY_SQUARE
        case .sampled: dualKind = AANKA_SECONDARY_SAMPLED
        case .stipple: dualKind = AANKA_SECONDARY_STIPPLE
        }
        let stage = floor(Double(sequence)/max(0.1,min(4,profile.dualSpacing)))
        let seed = UInt64(max(0,stage))
        let shiftX = sin(stage*2.399963)*0.21+(brushNoise(seed &* 2 &+ 3)-0.5)*profile.dualScatter
        let shiftY = (brushNoise(seed &* 2 &+ 4)-0.5)*profile.dualScatter
        let angle = profile.dualAngle * .pi/180
        let image = profile.grainImage.flatMap { $0.valid ? $0 : nil }
        let bitmap = profile.dualBitmap.flatMap { tip in
            (1...128).contains(tip.width) && (1...128).contains(tip.height) &&
                tip.coverage.count == tip.width*tip.height ? tip : nil
        }
        let imageBytes = image?.pixels ?? Data()
        let tipSamples = bitmap?.coverage ?? []
        imageBytes.withUnsafeBytes { (pixels:UnsafeRawBufferPointer) in
            tipSamples.withUnsafeBufferPointer { samples in
                let grain = AankaGrain(samples:pixels.bindMemory(to:UInt8.self).baseAddress,
                    width:Int32(image?.width ?? 0),height:Int32(image?.height ?? 0),kind:grainKind,scale:profile.grainScale,
                    cosine:grainCosine,sine:grainSine,contrast:profile.grainContrast ?? 0,
                    brightness:profile.grainBrightness ?? 0,inverted:profile.grainInverted == true)
                let tip = AankaSecondaryTip(samples:samples.isEmpty ? nil : samples.baseAddress,
                    width:Int32(bitmap?.width ?? 0),height:Int32(bitmap?.height ?? 0),kind:dualKind,
                    shift_x:shiftX,shift_y:shiftY,size:max(0.05,profile.dualSize),cosine:cos(angle),sine:sin(angle),radius:radius)
                body(AankaDabTexture(grain:grain,tip:tip,strength:strength,granulation:granulation,
                    origin_x:origin.x,origin_y:origin.y,grain_mode:(profile.grainMode ?? .multiply).native,
                    tip_mode:profile.dualMode.native,uses_paper:usesPaper))
            }
        }
    }

    private func readNativeTip(_ body: (AankaBrushTip) -> Void) {
        guard let stamp else {
            body(AankaBrushTip())
            return
        }
        stamp.samples.withUnsafeBufferPointer { samples in
            body(AankaBrushTip(samples:samples.baseAddress,width:Int32(stamp.width),height:Int32(stamp.height),
                               roundness:stamp.roundness ?? 1,flip_x:stamp.flipX == true,flip_y:stamp.flipY == true))
        }
    }
}

func nativeBrushColor(_ value: SIMD4<Float>) -> AankaRGBA {
    AankaRGBA(r:value.x,g:value.y,b:value.z,a:value.w)
}

func mixBrushPigment(_ first: SIMD4<Float>,_ second: SIMD4<Float>,_ amount: Float) -> SIMD4<Float> {
    let mixed = aanka_mix_pigment(nativeBrushColor(first),nativeBrushColor(second),amount)
    return SIMD4(mixed.r,mixed.g,mixed.b,mixed.a)
}
