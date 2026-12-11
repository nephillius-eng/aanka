import CoreGraphics

extension DabFootprint {
    func nativeDab(for engine: StrokeEngine, inverse: CGAffineTransform) -> AankaDab? {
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
        default: return nil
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

    func readNativeTip(_ body: (AankaBrushTip) -> Void) {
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

func mixBrushPigment(_ first: SIMD4<Float>,_ second: SIMD4<Float>,_ amount: Float) -> SIMD4<Float> {
    let a = AankaRGBA(r:first.x,g:first.y,b:first.z,a:first.w)
    let b = AankaRGBA(r:second.x,g:second.y,b:second.z,a:second.w)
    let mixed = aanka_mix_pigment(a,b,amount)
    return SIMD4(mixed.r,mixed.g,mixed.b,mixed.a)
}
