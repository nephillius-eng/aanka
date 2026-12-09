import AppKit

struct SymmetryRuler: Codable, Equatable {
    var center: CGPoint
    var angle: Double = .pi / 2
    var axes = 1
    var lineSymmetry = true

    var valid: Bool {
        (1...12).contains(axes) && abs(center.x) <= 65536 && abs(center.y) <= 65536 &&
            angle.isFinite && abs(angle) <= 2 * .pi
    }

    var axisAngles: [Double] {
        let stride = (lineSymmetry ? Double.pi : 2 * .pi) / Double(axes)
        return (0..<axes).map { angle + Double($0) * stride }
    }

    func transforms(layerOrigin: CGPoint = .zero) -> [CGAffineTransform] {
        let localCenter = CGPoint(x:center.x-layerOrigin.x,y:center.y-layerOrigin.y)
        func aroundCenter(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> CGAffineTransform {
            CGAffineTransform(a:a,b:b,c:c,d:d,tx:localCenter.x-a*localCenter.x-c*localCenter.y,
                              ty:localCenter.y-b*localCenter.x-d*localCenter.y)
        }
        var copies: [CGAffineTransform] = [.identity]
        for i in 0..<axes {
            let phase = 2 * Double.pi * Double(i) / Double(axes)
            if i > 0 { copies.append(aroundCenter(cos(phase),sin(phase),-sin(phase),cos(phase))) }
            if lineSymmetry {
                let reflection = phase + 2*angle
                copies.append(aroundCenter(cos(reflection),sin(reflection),sin(reflection),-cos(reflection)))
            }
        }
        return copies
    }
}

extension Painting {
    func setSymmetry(_ ruler: SymmetryRuler?, action: String) {
        let before = symmetry
        guard ruler != before else { return }
        symmetry = ruler
        redrawOverlay()
        record(action, undo:{ [weak self] in
            self?.symmetry = before
            self?.redrawOverlay()
        }, redo:{ [weak self] in
            self?.symmetry = ruler
            self?.redrawOverlay()
        })
    }
}
