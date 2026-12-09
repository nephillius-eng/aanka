import AppKit

struct PerspectiveRuler: Codable, Equatable {
    enum Family: Equatable {
        case vanishing(Int), horizontal, vertical, curved(Int)
    }

    var points: [CGPoint]
    var fisheye: FisheyeProjection?

    var valid: Bool {
        if let fisheye { return points.isEmpty && fisheye.valid }
        return (1...3).contains(points.count) && points.allSatisfy { abs($0.x) <= 65536 && abs($0.y) <= 65536 }
    }

    var families: [Family] {
        if fisheye != nil { return (0..<3).map(Family.curved) }
        var result = points.indices.map(Family.vanishing)
        if points.count == 1 { result.append(.horizontal) }
        if points.count < 3 { result.append(.vertical) }
        return result
    }

    static func centered(count: Int, width: Double, height: Double) -> Self {
        switch count {
        case 1: return Self(points:[CGPoint(x:width*0.5,y:height*0.4)])
        case 2: return Self(points:[CGPoint(x:width*0.15,y:height*0.4), CGPoint(x:width*0.85,y:height*0.4)])
        default: return Self(points:[CGPoint(x:width*0.15,y:height*0.4), CGPoint(x:width*0.85,y:height*0.4),
                                      CGPoint(x:width*0.5,y:height*0.13)])
        }
    }

    func axis(_ family: Family, through origin: CGPoint) -> CGVector? {
        switch family {
        case .curved(let index):
            guard let fisheye, let curve = fisheye.line(index:index,through:origin) else { return nil }
            return curve.screenTangent(at:origin,projection:fisheye)
        case .horizontal: return CGVector(dx:1,dy:0)
        case .vertical: return CGVector(dx:0,dy:1)
        case .vanishing(let index):
            let dx = points[index].x-origin.x, dy = points[index].y-origin.y
            let length = hypot(dx,dy)
            return length > 0.001 ? CGVector(dx:dx/length,dy:dy/length) : nil
        }
    }
}

struct PerspectiveStroke {
    let ruler: PerspectiveRuler
    let origin: CGPoint
    let threshold: Double
    let strength: Double
    private(set) var family: PerspectiveRuler.Family?
    private var direction: CGVector?
    private(set) var curve: FisheyeLine?

    init(ruler: PerspectiveRuler, origin: CGPoint, threshold: Double, strength: Double) {
        self.ruler = ruler
        self.origin = origin
        self.threshold = threshold
        self.strength = strength
    }

    mutating func project(_ sample: PenSample, final: Bool) -> PenSample {
        let dx = sample.point.x-origin.x, dy = sample.point.y-origin.y
        if let fisheye = ruler.fisheye, !fisheye.contains(origin) { return sample }
        if direction == nil && (hypot(dx,dy) >= threshold || final) {
            var best = -1.0
            for candidate in ruler.families {
                guard let axis = ruler.axis(candidate, through:origin), axis != .zero else { continue }
                let alignment = abs(dx*axis.dx+dy*axis.dy)
                if alignment > best {
                    best = alignment
                    family = candidate
                    direction = axis
                }
            }
            if case .curved(let index) = family { curve = ruler.fisheye?.line(index:index,through:origin) }
        }
        var result = sample
        if let fisheye = ruler.fisheye, let curve {
            let constrained = fisheye.point(on:curve.nearest(to:fisheye.ray(at:sample.point)))
            result.point.x += (constrained.x-sample.point.x)*strength
            result.point.y += (constrained.y-sample.point.y)*strength
        } else if let direction {
            let along = dx*direction.dx+dy*direction.dy
            result.point.x += (along*direction.dx-dx)*strength
            result.point.y += (along*direction.dy-dy)*strength
        } else {
            // Short initial motion stays at the contact point until the direction is known.
            result.point = origin
        }
        return result
    }
}

extension Painting {
    func setPerspective(_ ruler: PerspectiveRuler?, action: String) {
        let before = perspective
        guard ruler != before else { return }
        perspective = ruler
        redrawOverlay()
        record(action, undo:{ [weak self] in
            self?.perspective = before
            self?.redrawOverlay()
        }, redo:{ [weak self] in
            self?.perspective = ruler
            self?.redrawOverlay()
        })
    }
}
