import AppKit

struct GeometricRuler: Codable, Equatable {
    enum Kind: String, CaseIterable, Codable {
        case linear = "Linear Ruler"
        case bezier = "Bézier Ruler"
        case ellipse = "Ellipse Ruler"
        case parallel = "Parallel Lines"
        case concentric = "Concentric Circles"
        case focus = "Focus Lines"

        var handles: Int {
            switch self {
            case .bezier: 4
            case .ellipse: 3
            case .concentric, .focus: 1
            default: 2
            }
        }
    }

    var kind: Kind
    var points: [CGPoint]

    var valid: Bool {
        points.count == kind.handles && points.allSatisfy { abs($0.x) <= 65536 && abs($0.y) <= 65536 }
    }

    init(kind: Kind, points: [CGPoint]) {
        self.kind = kind
        self.points = points
    }

    init(kind: Kind, width: Double, height: Double) {
        self.kind = kind
        let center = CGPoint(x:width/2,y:height/2)
        switch kind {
        case .linear,.parallel:
            points = [CGPoint(x:width*0.25,y:height*0.62),CGPoint(x:width*0.75,y:height*0.38)]
        case .bezier:
            points = [CGPoint(x:width*0.2,y:height*0.63),CGPoint(x:width*0.36,y:height*0.18),
                      CGPoint(x:width*0.64,y:height*0.82),CGPoint(x:width*0.8,y:height*0.37)]
        case .ellipse:
            points = [center,CGPoint(x:width*0.75,y:center.y),CGPoint(x:center.x,y:height*0.68)]
        case .concentric,.focus:
            points = [center]
        }
    }

    func unit(from a: CGPoint,to b: CGPoint) -> CGVector {
        let dx = b.x-a.x, dy = b.y-a.y
        let length = hypot(dx,dy)
        return length > 0.001 ? CGVector(dx:dx/length,dy:dy/length) : CGVector(dx:1,dy:0)
    }

    mutating func moveHandle(_ index: Int,to location: CGPoint) {
        let old = points[index]
        switch (kind,index) {
        case (.ellipse,0):
            points = points.map { CGPoint(x:$0.x+location.x-old.x,y:$0.y+location.y-old.y) }
        case (.ellipse,1):
            let radius = hypot(points[2].x-points[0].x,points[2].y-points[0].y)
            let axis = unit(from:points[0],to:location)
            points[1] = location
            points[2] = CGPoint(x:points[0].x-radius*axis.dy,y:points[0].y+radius*axis.dx)
        case (.ellipse,2):
            let axis = unit(from:points[0],to:points[1])
            let length = max(1,abs((location.y-points[0].y)*axis.dx-(location.x-points[0].x)*axis.dy))
            points[2] = CGPoint(x:points[0].x-length*axis.dy,y:points[0].y+length*axis.dx)
        default:
            points[index] = location
        }
        points = points.map { CGPoint(x:max(-65536,min(65536,$0.x)),y:max(-65536,min(65536,$0.y))) }
    }

    func shape() -> RulerConstraint? {
        switch kind {
        case .linear: return .line(origin:points[0],axis:unit(from:points[0],to:points[1]))
        case .bezier:
            return .path((0...256).map { index in
                let t = Double(index)/256, u = 1-t
                let weights = [u*u*u,3*u*u*t,3*u*t*t,t*t*t]
                return zip(points,weights).reduce(CGPoint.zero) {
                    CGPoint(x:$0.x+$1.0.x*$1.1,y:$0.y+$1.0.y*$1.1)
                }
            })
        case .ellipse:
            let axis = unit(from:points[0],to:points[1])
            let a = max(1,hypot(points[1].x-points[0].x,points[1].y-points[0].y))
            let b = max(1,hypot(points[2].x-points[0].x,points[2].y-points[0].y))
            return .path((0...256).map { index in
                let theta = Double(index)*2 * .pi/256
                let x = a*cos(theta), y = b*sin(theta)
                return CGPoint(x:points[0].x+x*axis.dx-y*axis.dy,y:points[0].y+x*axis.dy+y*axis.dx)
            })
        default: return nil
        }
    }

    func constraint(from start: CGPoint) -> RulerConstraint? {
        switch kind {
        case .parallel: return .line(origin:start,axis:unit(from:points[0],to:points[1]))
        case .concentric:
            let radius = hypot(start.x-points[0].x,start.y-points[0].y)
            return radius > 0.001 ? .circle(center:points[0],radius:radius) : nil
        case .focus:
            let length = hypot(start.x-points[0].x,start.y-points[0].y)
            return length > 0.001 ? .line(origin:points[0],axis:unit(from:points[0],to:start)) : nil
        default: return shape()
        }
    }

    func guides(width: Double,height: Double) -> [RulerConstraint] {
        if let shape = shape() { return [shape] }
        let spacing = max(1,min(width,height)/9)
        switch kind {
        case .parallel:
            let axis = unit(from:points[0],to:points[1])
            return (-30...30).map { index in
                let distance = Double(index)*hypot(width,height)/18
                let origin = CGPoint(x:points[0].x-distance*axis.dy,y:points[0].y+distance*axis.dx)
                return .line(origin:origin,axis:axis)
            }
        case .concentric:
            return (1...18).map { .circle(center:points[0],radius:spacing*Double($0)) }
        case .focus:
            return (0..<12).map {
                let phase = Double($0) * .pi/12
                return .line(origin:points[0],axis:CGVector(dx:cos(phase),dy:sin(phase)))
            }
        default: return []
        }
    }
}

enum RulerConstraint {
    case line(origin: CGPoint, axis: CGVector)
    case circle(center: CGPoint, radius: Double)
    case path([CGPoint])

    private func nearest(_ point: CGPoint, fallback: CGPoint?) -> CGPoint {
        switch self {
        case let .line(origin,axis):
            let t = (point.x-origin.x)*axis.dx+(point.y-origin.y)*axis.dy
            return CGPoint(x:origin.x+t*axis.dx,y:origin.y+t*axis.dy)
        case let .circle(center,radius):
            let source = hypot(point.x-center.x,point.y-center.y) > 0.001 ? point : fallback ?? point
            let x = source.x-center.x, y = source.y-center.y
            let length = hypot(x,y)
            guard length > 0.001 else { return point }
            return CGPoint(x:center.x+x*radius/length,y:center.y+y*radius/length)
        case let .path(path):
            var best = point, lowest = Double.infinity
            for (a,b) in zip(path,path.dropFirst()) {
                let dx = b.x-a.x, dy = b.y-a.y
                let length = dx*dx+dy*dy
                let t = length > 0 ? brushUnit(((point.x-a.x)*dx+(point.y-a.y)*dy)/length) : 0
                let projected = CGPoint(x:a.x+t*dx,y:a.y+t*dy)
                let x = projected.x-point.x, y = projected.y-point.y
                let error = x*x+y*y
                if error < lowest { lowest = error; best = projected }
            }
            return best
        }
    }

    func project(_ sample: PenSample,strength: Double,fallback: CGPoint? = nil) -> PenSample {
        let position = nearest(sample.point,fallback:fallback)
        var result = sample
        result.point.x += (position.x-sample.point.x)*strength
        result.point.y += (position.y-sample.point.y)*strength
        return result
    }
}

extension Painting {
    func setGeometricRuler(_ ruler: GeometricRuler?,action: String) {
        let before = geometricRuler
        guard ruler != before else { return }
        geometricRuler = ruler
        redrawOverlay()
        record(action,undo:{ [weak self] in
            self?.geometricRuler = before
            self?.redrawOverlay()
        },redo:{ [weak self] in
            self?.geometricRuler = ruler
            self?.redrawOverlay()
        })
    }
}

struct GeometricStroke {
    let ruler: GeometricRuler
    let start: CGPoint
    let threshold: Double
    let strength: Double
    private(set) var constraint: RulerConstraint?
    private var lastDirectionPoint: CGPoint

    init(ruler: GeometricRuler,start: CGPoint,threshold: Double,strength: Double) {
        self.ruler = ruler
        self.start = start
        self.threshold = threshold
        self.strength = strength
        constraint = ruler.constraint(from:start)
        lastDirectionPoint = start
    }

    mutating func project(_ sample: PenSample,final: Bool = false) -> PenSample {
        if constraint == nil && ruler.kind == .focus {
            if final || hypot(sample.point.x-start.x,sample.point.y-start.y) >= threshold {
                constraint = ruler.constraint(from:sample.point)
            } else {
                var held = sample
                held.point = start
                return held
            }
        }
        if ruler.kind == .concentric,
           hypot(sample.point.x-ruler.points[0].x,sample.point.y-ruler.points[0].y)>0.001 {
            lastDirectionPoint = sample.point
        }
        return constraint?.project(sample,strength:strength,fallback:lastDirectionPoint) ?? sample
    }
}
