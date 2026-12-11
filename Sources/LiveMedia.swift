import AppKit

struct WaterMedia: Codable, Equatable {
    var water = 0.60
    var pigment = 0.66
    var granulation = 0.42
    var edgeDarkening = 0.45
}

struct ImpastoMedia: Codable, Equatable {
    var thickness = 0.68
    var pickup = 0.33
    var ridges = 0.62
    var lightAngle = -45.0
}

struct ImpastoEngine: BrushEngine {
    let kind = StrokeEngine.impasto

    func coverage(_ point: CGPoint,dab: DabFootprint) -> Double {
        let local = dab.local(point)
        let distance = hypot(local.x,local.y)
        guard distance < 1.04 else { return 0 }
        let strength = brushUnit(dab.profile.impastoSettings.ridges)
        let phase = local.y*(9+strength*19)+sin(local.x*3.6)*0.27
        return dab.stampCoverage(point)*(1-strength*0.42*(0.5+0.5*cos(phase)))
    }

    static func shade(at point: CGPoint,dab: DabFootprint,pressure: Double,tilt: Double,
                      paper: Double) -> Float {
        let media = dab.profile.impastoSettings
        let local = dab.local(point)
        let direction = media.lightAngle * .pi/180
        let lx = cos(direction)*dab.cosine+sin(direction)*dab.sine
        let ly = sin(direction)*dab.cosine-cos(direction)*dab.sine
        let ridge = brushUnit(media.ridges)
        let phase = local.y*(9+ridge*19)+sin(local.x*3.6)*0.27
        let body = max(0.05,1-local.x*local.x-local.y*local.y)
        let thickness = brushUnit(media.thickness)*(0.40+0.60*pressure)
        let slopeX = -local.x/body.squareRoot()
        let slopeY = -local.y/body.squareRoot()+sin(phase)*ridge*(0.55+0.45*tilt)
        let lit = -lx*slopeX-ly*slopeY
        let texture = (paper-0.5)*brushUnit(dab.profile.grainStrength)*0.13
        return Float(max(-0.65,min(0.48,lit*thickness*0.28+texture*thickness)))
    }

    static func light(_ color: SIMD4<Float>,by shade: Float) -> SIMD4<Float> {
        let alpha = color.w
        if shade >= 0 { return color + (SIMD4(repeating:alpha)-color)*shade }
        return SIMD4(color.x*(1+shade),color.y*(1+shade),color.z*(1+shade),alpha)
    }
}
