import AppKit
import simd

struct FisheyeProjection: Codable, Equatable {
    var center: CGPoint
    var radius: Double
    var fieldOfView = 180.0

    var valid: Bool {
        abs(center.x) <= 65536 && abs(center.y) <= 65536 &&
            (16...65536).contains(radius) && (90...210).contains(fieldOfView)
    }

    var halfAngle: Double { fieldOfView * .pi / 360 }

    func contains(_ point: CGPoint) -> Bool {
        hypot(point.x-center.x,point.y-center.y) <= radius
    }

    func ray(at point: CGPoint) -> SIMD3<Double> {
        let x = point.x-center.x, y = point.y-center.y
        let length = hypot(x,y)
        guard length > 0 else { return SIMD3(0,0,1) }
        let angle = min(length/radius,1)*halfAngle
        let scale = sin(angle)/length
        return SIMD3(x*scale,y*scale,cos(angle))
    }

    func point(on ray: SIMD3<Double>) -> CGPoint {
        let lateral = hypot(ray.x,ray.y)
        guard lateral > 0 else { return center }
        let scale = radius * atan2(lateral,ray.z) / (halfAngle*lateral)
        return CGPoint(x:center.x+ray.x*scale,y:center.y+ray.y*scale)
    }

    // Lines extending along one world axis lie in a plane through the camera.
    func line(index: Int, through point: CGPoint) -> FisheyeLine? {
        let axes: [SIMD3<Double>] = [SIMD3(1,0,0),SIMD3(0,1,0),SIMD3(0,0,1)]
        return FisheyeLine(ray:ray(at:point),axis:axes[index],halfAngle:halfAngle)
    }

    func grid() -> [(axis: Int, line: FisheyeLine)] {
        var lines: [(Int,FisheyeLine)] = []
        for index in [0,1] {
            for offset in -4...4 {
                let angle = Double(offset)*halfAngle/5
                let ray = index == 0 ? SIMD3(0,sin(angle),cos(angle)) : SIMD3(sin(angle),0,cos(angle))
                if let line = FisheyeLine(ray:ray,axis:index == 0 ? SIMD3(1,0,0) : SIMD3(0,1,0),halfAngle:halfAngle) {
                    lines.append((index,line))
                }
            }
        }
        for index in 0..<8 {
            let angle = Double(index) * .pi / 8
            if let line = FisheyeLine(ray:SIMD3(cos(angle),sin(angle),0),axis:SIMD3(0,0,1),halfAngle:halfAngle) {
                lines.append((2,line))
            }
        }
        return lines
    }
}

struct FisheyeLine {
    private let middle: SIMD3<Double>
    private let tangent: SIMD3<Double>
    private let limit: Double

    init?(ray: SIMD3<Double>, axis: SIMD3<Double>, halfAngle: Double) {
        let cross = simd_cross(ray,axis)
        guard simd_length_squared(cross)>1e-12 else { return nil }
        let normal = simd_normalize(cross)
        let forward = SIMD3<Double>(0,0,1)
        let nearest = forward-normal*normal.z
        let height = simd_length(nearest)
        if height < 1e-8 {
            guard halfAngle >= .pi/2 else { return nil }
            middle = ray
            limit = .pi
        } else {
            let edge = cos(halfAngle)/height
            guard edge < 1 else { return nil }
            middle = nearest/height
            limit = acos(max(-1,edge))
        }
        tangent = simd_normalize(simd_cross(normal,middle))
    }

    func angle(of ray: SIMD3<Double>) -> Double {
        atan2(simd_dot(ray,tangent),simd_dot(ray,middle))
    }

    private func ray(at angle: Double) -> SIMD3<Double> {
        middle*cos(angle)+tangent*sin(angle)
    }

    func nearest(to ray: SIMD3<Double>) -> SIMD3<Double> {
        self.ray(at:max(-limit,min(limit,angle(of:ray))))
    }

    func screenTangent(at point: CGPoint, projection: FisheyeProjection) -> CGVector {
        let phase = angle(of:projection.ray(at:point))
        let start = projection.point(on:ray(at:max(-limit,phase-0.001)))
        let end = projection.point(on:ray(at:min(limit,phase+0.001)))
        let dx = end.x-start.x, dy = end.y-start.y
        let length = hypot(dx,dy)
        return length > 1e-8 ? CGVector(dx:dx/length,dy:dy/length) : .zero
    }

    func path(in projection: FisheyeProjection, segments: Int) -> [CGPoint] {
        (0...segments).map { index in
            projection.point(on:ray(at:limit*(2*Double(index)/Double(segments)-1)))
        }
    }
}
