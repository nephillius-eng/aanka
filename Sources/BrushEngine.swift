import AppKit

enum StrokeEngine: String, CaseIterable, Codable, Identifiable {
    case pixel = "Pixel Brush", smudge = "Color Smudge", bristle = "Bristle"
    case airbrush = "Airbrush", eraser = "Eraser", pencil = "Pixel Pencil", watercolor = "Watercolor"
    case impasto = "Impasto Paint"
    case sketch = "Sketch", hatching = "Hatching", spray = "Particle Spray"
    var id: Self { self }

    var symbol: String {
        switch self {
        case .pixel: "paintbrush.pointed"
        case .smudge: "drop.halffull"
        case .bristle: "paintbrush"
        case .airbrush: "wind"
        case .eraser: "eraser"
        case .pencil: "pencil.tip"
        case .watercolor: "drop"
        case .impasto: "paintbrush.pointed.fill"
        case .sketch: "scribble"
        case .hatching: "line.3.horizontal.decrease"
        case .spray: "sparkles"
        }
    }

    var defaultSize: Double {
        switch self {
        case .pixel: 18
        case .smudge: 64
        case .bristle: 35
        case .airbrush: 100
        case .eraser: 48
        case .pencil: 3
        case .watercolor: 55
        case .impasto: 38
        case .sketch: 22
        case .hatching: 40
        case .spray: 76
        }
    }

    var buildsPaint: Bool { self == .smudge || self == .airbrush || self == .watercolor || self == .impasto || self == .spray }
}

enum BrushFamily: String, CaseIterable, Identifiable {
    case all = "All Brushes", ink = "Pen & Pencil", paint = "Paint", blend = "Blend"
    case effects = "Effects", erase = "Erasers", imported = "Imported"
    var id: Self { self }

    func contains(_ engine: StrokeEngine) -> Bool {
        switch self {
        case .all: true
        case .ink: [.pixel,.pencil,.sketch].contains(engine)
        case .paint: [.bristle,.watercolor,.impasto].contains(engine)
        case .blend: engine == .smudge
        case .effects: [.airbrush,.spray,.hatching].contains(engine)
        case .erase: engine == .eraser
        case .imported: false
        }
    }

    func contains(_ tip: BrushTip) -> Bool {
        self == .all || (self == .ink && tip != .wash) || (self == .paint && tip == .wash)
    }
}

enum StabilizerKind: String, CaseIterable, Codable, Identifiable {
    case none = "Off", string = "Pulled String", average = "Moving Average", exponential = "Exponential", inertia = "Inertia"
    var id: Self { self }
}

enum StabilizerSpeed: String, CaseIterable, Codable, Identifiable {
    case fixed = "Fixed"
    case steady = "Steady Slow Strokes"
    case responsive = "Reduce Lag at Speed"
    var id: Self { self }

    func strength(_ base: Double, speed: Double) -> Double {
        guard base > 0 else { return 0 }
        let pace = brushUnit(speed/700)
        switch self {
        case .fixed: return base
        case .steady: return base+(1-base)*0.38*(1-pace)
        case .responsive: return base*(1-0.78*pace)
        }
    }
}

enum BrushInput: String, CaseIterable, Codable, Identifiable {
    case off = "Off", pressure = "Pressure", tilt = "Tilt", velocity = "Velocity", direction = "Direction", random = "Random"
    var id: Self { self }
}

enum DynamicTarget: String, CaseIterable, Codable, Identifiable {
    case size = "Size", rotation = "Rotation", roundness = "Roundness", scatterX = "Scatter X", scatterY = "Scatter Y"
    case opacity = "Opacity", flow = "Flow", mixing = "Color Mix", texture = "Texture Strength"
    case dabDensity = "Tip Density", spacing = "Spacing"
    var id: Self { self }
    var neutral: Double {
        switch self {
        case .rotation, .scatterX, .scatterY: 0
        default: 1
        }
    }
}

struct CurvePoint: Codable, Equatable, Identifiable {
    var x: Double
    var y: Double
    var id: Double { x }
}

enum CurvePreset: String, CaseIterable, Identifiable {
    case linear = "Linear", soft = "Soft", firm = "Firm", smooth = "S-Curve", inverse = "Inverse"
    var id: Self { self }
    var curve: TransferCurve {
        let values: [Double]
        switch self {
        case .linear: values = [0,0.25,0.5,0.75,1]
        case .soft: values = [0,0.5,0.71,0.87,1]
        case .firm: values = [0,0.06,0.25,0.56,1]
        case .smooth: values = [0,0.13,0.5,0.87,1]
        case .inverse: values = [1,0.75,0.5,0.25,0]
        }
        return TransferCurve(values:values)
    }
}

struct TransferCurve: Codable, Equatable {
    var values: [Double] = [0, 0.25, 0.5, 0.75, 1]
    var customPoints: [CurvePoint]?

    var points: [CurvePoint] {
        if let customPoints, (2...16).contains(customPoints.count),
           customPoints.first?.x == 0, customPoints.last?.x == 1,
           zip(customPoints,customPoints.dropFirst()).allSatisfy({ $0.x < $1.x }) { return customPoints }
        let heights = values.count == 5 ? values : [0,0.25,0.5,0.75,1]
        return heights.enumerated().map { CurvePoint(x:Double($0.offset)/4,y:brushUnit($0.element)) }
    }

    func value(_ input: Double) -> Double {
        if customPoints != nil {
            let points = points
            let x = brushUnit(input)
            let right = points.dropFirst().firstIndex { $0.x >= x } ?? points.count-1
            let left = right-1
            let a = points[left], b = points[right]
            let width = b.x-a.x
            let t = (x-a.x)/width
            let slope = (b.y-a.y)/width
            func tangent(_ before: Double,_ after: Double) -> Double {
                guard before*after > 0 else { return 0 }
                return 2*before*after/(before+after)
            }
            let p = points[max(0,left-1)], q = points[min(points.count-1,right+1)]
            let startSlope = left == 0 ? slope : tangent((a.y-p.y)/(a.x-p.x),slope)
            let endSlope = right == points.count-1 ? slope : tangent(slope,(q.y-b.y)/(q.x-b.x))
            let t2 = t*t, t3 = t2*t
            let value = (2*t3-3*t2+1)*a.y+(t3-2*t2+t)*width*startSlope+(-2*t3+3*t2)*b.y+(t3-t2)*width*endSlope
            return min(max(a.y,b.y),max(min(a.y,b.y),value))
        }
        guard values.count == 5 else { return brushUnit(input) }
        let x = brushUnit(input) * 4
        let section = min(3, Int(x))
        let t = x - Double(section)
        let a = brushUnit(values[section]), b = brushUnit(values[section + 1])
        let left = brushUnit(values[max(0, section - 1)])
        let right = brushUnit(values[min(4, section + 2)])
        let t2 = t*t, t3 = t2*t
        let slopeA = (b-left)*0.5, slopeB = (right-a)*0.5
        let cubic = (2*t3-3*t2+1)*a + (t3-2*t2+t)*slopeA + (-2*t3+3*t2)*b + (t3-t2)*slopeB
        return min(max(a,b), max(min(a,b), cubic))
    }
}

struct DynamicControl: Codable, Equatable {
    var input: BrushInput = .off
    var minimum: Double = 0
    var maximum: Double = 1
    var jitter: Double = 0
    var curve = TransferCurve()

    func value(input value: Double, random: Double, neutral: Double) -> Double {
        guard input != .off else { return neutral }
        return brushUnit(minimum + (maximum-minimum) * curve.value(value) + (random*2-1)*jitter)
    }
}

enum BrushEdge: String, Codable, CaseIterable, Identifiable {
    case crisp = "Off", standard = "Standard", smooth = "Smooth"
    var id: Self { self }
}

enum BrushTexture: String, Codable, CaseIterable, Identifiable {
    case none = "None", paper = "Paper Tooth", canvas = "Canvas Weave", stipple = "Stipple"
    var id: Self { self }
}

enum DualTip: String, Codable, CaseIterable, Identifiable {
    case none = "None", round = "Round", square = "Square", stipple = "Stipple", sampled = "Imported Tip"
    var id: Self { self }
}

enum AlphaCombine: String, Codable, CaseIterable, Identifiable {
    case multiply = "Multiply", subtract = "Subtract", intersect = "Intersect"
    var id: Self { self }

    func combine(_ primary: Double, _ secondary: Double) -> Double {
        switch self {
        case .multiply: primary * secondary
        case .subtract: max(0, primary - secondary)
        case .intersect: min(primary, secondary)
        }
    }
}

enum SmudgeMode: String, Codable, CaseIterable, Identifiable {
    case smear = "Smearing", dull = "Dulling"
    var id: Self { self }
}

struct DualBitmap: Codable, Equatable {
    let width: Int
    let height: Int
    let coverage: [UInt16]

    init(_ brush: ImportedBrush) {
        let scale = min(1, 128 / Double(max(brush.width, brush.height)))
        width = max(1, Int(Double(brush.width)*scale))
        height = max(1, Int(Double(brush.height)*scale))
        var reduced: [UInt16] = []
        for y in 0..<height {
            for x in 0..<width {
                let sx = min(brush.width-1,Int((Double(x)+0.5)/scale))
                let sy = min(brush.height-1,Int((Double(y)+0.5)/scale))
                reduced.append(brush.samples[sy*brush.width+sx])
            }
        }
        coverage = reduced
    }

    func sample(_ x: Double, _ y: Double) -> Double {
        let side = Double(max(width,height))
        let u = Int(floor((x*side+Double(width))/2))
        let v = Int(floor((y*side+Double(height))/2))
        guard u>=0, v>=0, u<width, v<height, coverage.count==width*height else { return 0 }
        return Double(coverage[v*width+u])/65535
    }
}

struct BrushQuickSettings: Codable, Equatable {
    var diameter: Double
    var opacity: Double
    var smoothing: Double

    var valid: Bool {
        (1...300).contains(diameter) && (0.01...1).contains(opacity) && (0...1).contains(smoothing)
    }
}

struct BrushProfile: Codable, Equatable {
    var quickSettings: BrushQuickSettings?
    var engine: StrokeEngine = .pixel
    var stabilizer: StabilizerKind = .exponential
    var pressureSmoothing: Double = 0.24
    var stabilizerSpeed: StabilizerSpeed?
    var postCorrection: Double?
    var preserveCorners: Bool?
    var catchUpOnRelease: Bool?
    var dynamics: [DynamicTarget: DynamicControl] = [:]
    var flow: Double = 1
    var amount: Double = 1
    var density: Double = 1
    var dabCap: Double = 1
    var hardness: Double = 1
    var spacing: Double = 0
    var continuousSpacing: Bool?
    var spacingFollowsTip: Bool?
    var dabDensity: Double?
    var compensateDabDensity: Bool?
    var scatterFollowsStroke: Bool?
    var fillsStrokeGaps: Bool { continuousSpacing ?? (engine != .spray && engine != .hatching) }
    var angle: Double = 0
    var roundness: Double = 1
    var scatter: Double = 0
    var buildUp = false
    var grain: BrushTexture = .none
    var grainStrength: Double = 0.45
    var grainScale: Double = 1
    var grainMode: AlphaCombine?
    var grainImage: GrainImage?
    var grainInverted: Bool?
    var grainAngle: Double?
    var grainContrast: Double?
    var grainBrightness: Double?
    var hasGrain: Bool { grain != .none || grainImage?.valid == true }
    var dual: DualTip = .none
    var dualMode: AlphaCombine = .multiply
    var dualSize: Double = 0.58
    var dualSpacing: Double = 0.7
    var dualScatter: Double = 0
    var dualAngle: Double = 0
    var dualBitmap: DualBitmap?
    var basicPressure: Bool?
    var paintBlend: LayerBlend?
    var edge: BrushEdge?
    var startTaper: Double?
    var endTaper: Double?
    var smudgeMode: SmudgeMode = .smear
    var smudgeLength: Double = 0.65
    var smudgePickupRadius: Double?
    var smudgePreserveAlpha: Bool?
    var pickupRadius: Double { smudgePickupRadius ?? (smudgeMode == .dull ? 1 : 0.42) }
    var colorRate: Double = 0
    var sampleMerged = false
    var mediaDensity: Double = 0.5
    var wetness: Double = 0.55
    var waterMedia: WaterMedia?
    var impastoMedia: ImpastoMedia?
    var waterSettings: WaterMedia { waterMedia ?? WaterMedia(water:wetness) }
    var impastoSettings: ImpastoMedia { impastoMedia ?? ImpastoMedia() }
    var sprayRate: Double = 0.45
    var hatchAngle: Double = 45

    static func standard(_ engine: StrokeEngine) -> Self {
        var profile = BrushProfile()
        profile.engine = engine
        profile.buildUp = engine.buildsPaint
        switch engine {
        case .smudge:
            profile.hardness = 0.2
            profile.flow = 0.56
            profile.spacing = 0.13
        case .bristle:
            profile.flow = 0.79
            profile.spacing = 0.18
        case .airbrush:
            profile.hardness = 0
            profile.flow = 0.08
        case .watercolor:
            profile.hardness = 0.4
            profile.flow = 0.13
            profile.spacing = 0.2
            profile.grain = .paper
            profile.grainStrength = 0.22
        case .impasto:
            profile.hardness = 0.77
            profile.flow = 0.68
            profile.spacing = 0.12
            profile.roundness = 0.62
            profile.grain = .canvas
            profile.grainStrength = 0.23
        case .sketch:
            profile.flow = 0.46
            profile.spacing = 0.27
        case .hatching:
            profile.spacing = 0.14
        case .spray:
            profile.flow = 0.33
            profile.spacing = 0.23
        default: break
        }
        return profile
    }

    var supportsDensityCompensation: Bool {
        (buildUp || engine.buildsPaint) && engine != .eraser && engine != .airbrush && engine != .watercolor
    }

    func control(_ target: DynamicTarget) -> DynamicControl { dynamics[target] ?? DynamicControl() }

    mutating func setControl(_ target: DynamicTarget, _ control: DynamicControl) {
        if control == DynamicControl() { dynamics.removeValue(forKey: target) }
        else { dynamics[target] = control }
    }
}

enum BrushProfiles {
    private static let key = "aanka.brush-profiles.v1"

    static func load() -> [String: BrushProfile] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let profiles = try? JSONDecoder().decode([String: BrushProfile].self, from: data) else { return [:] }
        return profiles
    }

    static func save(_ profiles: [String: BrushProfile]) {
        if let data = try? JSONEncoder().encode(profiles) { UserDefaults.standard.set(data, forKey: key) }
    }
}

func brushUnit(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0 }

func brushNoise(_ seed: UInt64) -> Double {
    var x = seed &+ 0x9e3779b97f4a7c15
    x = (x ^ (x >> 30)) &* 0xbf58476d1ce4e5b9
    x = (x ^ (x >> 27)) &* 0x94d049bb133111eb
    return Double((x ^ (x >> 31)) >> 11) / 9_007_199_254_740_992
}

struct StrokeFilter {
    private(set) var last: PenSample
    private var rawLast: PenSample
    private var velocity = CGVector.zero
    private var samples: [CGPoint] = []
    private(set) var speed: Double = 0

    init(start: PenSample) {
        last = start
        rawLast = start
        samples = [start.point]
    }

    mutating func update(_ raw: PenSample, final: Bool, kind: StabilizerKind, strength: Double,
                         pressureStrength: Double, diameter: Double, speedMode: StabilizerSpeed = .fixed,
                         preserveCorners: Bool = false) -> PenSample {
        let incoming = CGVector(dx:last.point.x-rawLast.point.x,dy:last.point.y-rawLast.point.y)
        let dx = raw.point.x - rawLast.point.x, dy = raw.point.y - rawLast.point.y
        let elapsed = raw.time - rawLast.time
        if elapsed > 0 && elapsed.isFinite {
            let latest = Double(hypot(dx, dy)) / max(1.0/240, elapsed)
            speed += (latest - speed) * 0.32
        }
        rawLast = raw
        var strength = speedMode.strength(brushUnit(strength),speed:speed)
        if preserveCorners {
            let ax = -incoming.dx, ay = -incoming.dy
            let reach = hypot(ax,ay)*hypot(dx,dy)
            if reach > 3 && (ax*dx+ay*dy)/reach < 0.15 { strength *= 0.22 }
        }
        // Use elapsed time so that the smoothing does not depend on the tablet's report rate.
        let dt = elapsed > 0 && elapsed.isFinite ? max(1.0/300,min(1.0/24,elapsed)) : 1.0/120
        var output = raw
        if final || strength == 0 || kind == .none {
            velocity = .zero
        } else {
            let x = raw.point.x-last.point.x, y = raw.point.y-last.point.y
            switch kind {
            case .none: break
            case .exponential:
                let response = 0.002 + strength*strength*0.105
                let alpha = 1-exp(-dt/response)
                output.point = CGPoint(x:last.point.x+x*alpha, y:last.point.y+y*alpha)
            case .string:
                let leash = max(0.5, diameter * strength * 1.35)
                let distance = hypot(x,y)
                let advance = distance > leash ? (distance-leash)/distance : 0
                output.point = CGPoint(x:last.point.x+x*advance, y:last.point.y+y*advance)
            case .average:
                let count = 2 + Int((strength * 23).rounded())
                samples.append(raw.point)
                if samples.count > count { samples.removeFirst(samples.count-count) }
                let value = samples.reduce(CGPoint.zero) { CGPoint(x:$0.x+$1.x,y:$0.y+$1.y) }
                output.point = CGPoint(x:value.x/Double(samples.count),y:value.y/Double(samples.count))
            case .inertia:
                let spring = 0.67 - strength*0.52
                let carry = 0.45 + strength * 0.18
                velocity = CGVector(dx:velocity.dx*carry+x*spring,dy:velocity.dy*carry+y*spring)
                let reach = hypot(x,y)
                let travel = hypot(velocity.dx,velocity.dy)
                if travel > reach && travel > 0 {
                    velocity = CGVector(dx:velocity.dx*reach/travel,dy:velocity.dy*reach/travel)
                }
                output.point = CGPoint(x:last.point.x+velocity.dx,y:last.point.y+velocity.dy)
            }
        }
        let pressureAlpha = final ? 1 : 1-pow(brushUnit(pressureStrength)*0.85,dt*120)
        output.pressure = last.pressure + (raw.pressure-last.pressure)*pressureAlpha
        last = output
        return output
    }
}

struct DabDynamics {
    let sequence: UInt64
    let pressure: Double
    let tilt: CGVector
    let velocity: Double
    let direction: CGVector

    var tiltStrength: Double { brushUnit(hypot(tilt.dx, tilt.dy)) }
    var angle: Double { atan2(direction.dy,direction.dx) }
    var tiltAngle: Double { atan2(tilt.dy,tilt.dx) }

    func offset(for vector: CGVector, followingStroke: Bool) -> CGVector {
        guard followingStroke else { return vector }
        return CGVector(dx:vector.dx*direction.dx-vector.dy*direction.dy,
                        dy:vector.dx*direction.dy+vector.dy*direction.dx)
    }

    static func tipSpacingScale(angle: Double, along heading: Double, roundness: Double) -> Double {
        let relative = heading-angle
        return 1/hypot(cos(relative),sin(relative)/max(0.08,min(1,roundness)))
    }

    func response(_ target: DynamicTarget, _ profile: BrushProfile) -> Double {
        let control = profile.control(target)
        if control.input == .off { return target.neutral }
        let random = brushNoise(sequence &* 241 &+ UInt64(target.rawValue.utf8.reduce(0) { $0 + Int($1) }))
        let input: Double
        switch control.input {
        case .off: input = 0
        case .pressure: input = pressure
        case .tilt: input = target == .rotation ? (tiltAngle + .pi)/(2 * .pi) : tiltStrength
        case .velocity: input = brushUnit(velocity / 2400)
        case .direction: input = (angle + .pi)/(2 * .pi)
        case .random: input = random
        }
        return control.value(input: input, random: brushNoise(sequence &+ 19), neutral: target.neutral)
    }
}

protocol BrushEngine {
    var kind: StrokeEngine { get }
    func coverage(_ point: CGPoint, dab: DabFootprint) -> Double
}

struct DabFootprint {
    let center: CGPoint
    let radius: Double
    let cosine: Double
    let sine: Double
    let roundness: Double
    let feather: Double
    let profile: BrushProfile
    let tip: BrushTip
    let stamp: ImportedBrush?
    let sequence: UInt64
    var spread = 1.0
    var grainCosine = 1.0
    var grainSine = 0.0
    let connections: [CGPoint]
    let particles: [(CGPoint, Double)]
    let bristles: [(CGPoint, Double)]

    var bounds: CGRect {
        let extent = radius*spread
        var result = CGRect(x:center.x-extent-1,y:center.y-extent-1,width:2*extent+2,height:2*extent+2)
        for point in connections {
            result = result.union(CGRect(x:point.x-radius*0.18-1,y:point.y-radius*0.18-1,
                                         width:radius*0.36+2,height:radius*0.36+2))
        }
        return result
    }

    func local(_ point: CGPoint) -> CGPoint {
        let dx = (point.x-center.x)/radius, dy = (point.y-center.y)/radius
        return CGPoint(x:dx*cosine+dy*sine,y:(dy*cosine-dx*sine)/max(0.08,roundness))
    }

    func radial(_ distance: Double) -> Double {
        let boundary: Double
        switch profile.edge ?? .standard {
        case .crisp: boundary = distance <= 1 ? 1 : 0
        case .standard: boundary = brushUnit((1-distance)*radius+0.5)
        case .smooth: boundary = brushUnit((1-distance)*radius/1.8+0.5)
        }
        if feather >= 0.999 { return boundary }
        let gradient = brushUnit((1-distance)/max(0.01,1-feather))
        return boundary * gradient*gradient*(3-2*gradient)
    }

    func stampCoverage(_ point: CGPoint) -> Double {
        let p = local(point)
        if let stamp { return stamp.coverage(x:p.x,y:p.y) }
        return radial(hypot(p.x,p.y))
    }

    func texture(_ point: CGPoint) -> Double {
        let scale = max(0.15,min(12,profile.grainScale))
        let x = (point.x*grainCosine+point.y*grainSine)/scale
        let y = (point.y*grainCosine-point.x*grainSine)/scale
        let grain: Double
        if let image = profile.grainImage, image.valid {
            grain = image.sample(x:x,y:y)
        } else {
            switch profile.grain {
            case .none: return 1
            case .paper:
                let fibers = paperNoise(x*0.78,y*0.32), tooth = paperNoise(x*0.31,y*0.31)
                grain = brushUnit(0.20+0.49*tooth+0.22*fibers+0.13*paperNoise(x,y))
            case .canvas:
                let drift = 0.55*paperNoise(x*0.09,y*0.09)
                let warp = pow(abs(sin((x+drift)*0.78)),2)
                let weft = pow(abs(sin((y+drift)*0.78)),2)
                grain = brushUnit(0.26+0.52*max(warp,weft)+0.18*paperNoise(x*0.5,y*0.5))
            case .stipple:
                grain = 0.17+0.83*brushUnit((paperNoise(x*0.8,y*0.8)-0.22)*2)
            }
        }
        let contrast = 1+min(1,max(-1,profile.grainContrast ?? 0))
        let brightness = min(1,max(-1,profile.grainBrightness ?? 0))
        let adjusted = brushUnit((grain-0.5)*contrast+0.5+brightness)
        return profile.grainInverted == true ? 1-adjusted : adjusted
    }

    func secondary(_ point: CGPoint) -> Double {
        guard profile.dual != .none else { return 1 }
        let period = max(0.1, min(4,profile.dualSpacing))
        let stage = floor(Double(sequence)/period)
        let shift = sin(stage*2.399963)*0.21
        let scatter = profile.dualScatter
        let seed = UInt64(max(0,stage))
        let dx = shift+(brushNoise(seed*2+3)-0.5)*scatter
        let dy = (brushNoise(seed*2+4)-0.5)*scatter
        let base = local(point)
        let x = (base.x-dx)/max(0.05,profile.dualSize)
        let y = (base.y-dy)/max(0.05,profile.dualSize)
        let phi = profile.dualAngle * .pi/180
        let a = x*cos(phi)+y*sin(phi), b = y*cos(phi)-x*sin(phi)
        switch profile.dual {
        case .none: return 1
        case .round: return brushUnit((1-hypot(a,b))*radius+0.5)
        case .square: return brushUnit((1-max(abs(a),abs(b)))*radius+0.5)
        case .sampled: return profile.dualBitmap?.sample(a,b) ?? 1
        case .stipple:
            let seed = UInt64(bitPattern:Int64(Int(a*29)) &* 29873 ^ Int64(Int(b*29)) &* 7901)
            return hypot(a,b)<1 && brushNoise(seed)>0.35 ? 1 : 0
        }
    }
}

struct PixelEngine: BrushEngine {
    var kind = StrokeEngine.pixel
    func coverage(_ p: CGPoint, dab: DabFootprint) -> Double {
        let amount = dab.stampCoverage(p)
        guard dab.stamp == nil, kind == .pixel else { return amount }
        let local = dab.local(p)
        switch dab.tip {
        case .ink: return amount
        case .wash:
            let falloff = max(0,1-hypot(local.x,local.y))
            return amount*falloff*falloff
        case .marker: return amount*0.52
        case .pencil:
            let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
            let grain = (x &* 73_856_093) ^ (y &* 19_349_663)
            return amount*(0.23+Double((grain ^ (grain >> 8)) & 255)/340)
        }
    }
}

struct BristleEngine: BrushEngine {
    let kind = StrokeEngine.bristle
    func coverage(_ p: CGPoint, dab: DabFootprint) -> Double {
        let local = dab.local(p)
        if abs(local.x) > 1 || abs(local.y) > 1 { return 0 }
        var opacity = 0.0
        for (point, width) in dab.bristles {
            let dx = (local.x-point.x)*1.3, dy = local.y-point.y
            let distance = hypot(dx,dy)
            let strand = brushUnit((width-distance)*dab.radius+0.45)
            opacity += (1-opacity)*strand*0.78
        }
        return opacity*dab.stampCoverage(p)
    }
}

struct AirbrushEngine: BrushEngine {
    let kind = StrokeEngine.airbrush
    func coverage(_ p: CGPoint, dab: DabFootprint) -> Double {
        let local = dab.local(p)
        let r2 = local.x*local.x+local.y*local.y
        if r2 >= 1 { return 0 }
        return (exp(-r2*4.3)-exp(-4.3)) / (1-exp(-4.3))
    }
}

struct PencilEngine: BrushEngine {
    let kind = StrokeEngine.pencil
    func coverage(_ p: CGPoint, dab: DabFootprint) -> Double {
        let local = dab.local(p)
        return max(abs(local.x),abs(local.y))<=1 ? 1 : 0
    }
}

struct WatercolorEngine: BrushEngine {
    let kind = StrokeEngine.watercolor
    func coverage(_ p: CGPoint, dab: DabFootprint) -> Double {
        let local = dab.local(p)
        let media = dab.profile.waterSettings
        let wet = brushUnit(media.water)
        let paperEdge = brushNoise(UInt64(bitPattern:Int64(Int(p.x.rounded(.down))) &* 83492791 ^
                                                    Int64(Int(p.y.rounded(.down))) &* 2971215073))
        let radius = 1+wet*(0.13+0.14*paperEdge)
        let distance = hypot(local.x,local.y)/radius
        guard distance < 1.02 else { return 0 }
        let core = 0.19+max(0,1-distance)*0.34
        let band = (distance-(0.79+wet*0.08))/0.095
        let rim = exp(-band*band)*brushUnit(media.edgeDarkening)*0.67
        return brushUnit(core+rim)*dab.radial(distance)
    }
}

struct SketchEngine: BrushEngine {
    let kind = StrokeEngine.sketch
    func coverage(_ p: CGPoint, dab: DabFootprint) -> Double {
        var alpha = dab.stampCoverage(p)*0.21
        for point in dab.connections {
            let dx = point.x-dab.center.x, dy = point.y-dab.center.y
            let length = max(0.000001,dx*dx+dy*dy)
            let u = brushUnit(((p.x-dab.center.x)*dx+(p.y-dab.center.y)*dy)/length)
            let d = hypot(p.x-dab.center.x-dx*u,p.y-dab.center.y-dy*u)
            let thin = brushUnit(dab.radius*0.07+0.5-d)*0.67
            alpha = max(alpha,thin)
        }
        return alpha
    }
}

struct HatchingEngine: BrushEngine {
    let kind = StrokeEngine.hatching
    func coverage(_ p: CGPoint, dab: DabFootprint) -> Double {
        let angle = dab.profile.hatchAngle * .pi/180
        let normal = -p.x*sin(angle)+p.y*cos(angle)
        let interval = max(2,dab.radius*(0.42-0.31*brushUnit(dab.profile.mediaDensity)))
        let phase = abs(normal/interval-(normal/interval).rounded())*interval
        let width = max(0.55,interval*0.17)
        return brushUnit(width+0.5-phase)*dab.stampCoverage(p)
    }
}

struct SprayEngine: BrushEngine {
    let kind = StrokeEngine.spray
    func coverage(_ p: CGPoint, dab: DabFootprint) -> Double {
        let dx = (p.x-dab.center.x)/dab.radius, dy = (p.y-dab.center.y)/dab.radius
        if dx*dx+dy*dy > 1.14 { return 0 }
        var coverage = 0.0
        for (center, size) in dab.particles {
            let distance = hypot(dx-center.x,dy-center.y)
            let amount = brushUnit((size-distance)*dab.radius+0.5)
            coverage = max(coverage,amount)
            if coverage >= 1 { break }
        }
        return coverage
    }
}

struct EraserEngine: BrushEngine {
    let kind = StrokeEngine.eraser
    func coverage(_ p: CGPoint, dab: DabFootprint) -> Double { dab.stampCoverage(p) }
}

struct ColorSmudgeEngine: BrushEngine {
    let kind = StrokeEngine.smudge
    func coverage(_ p: CGPoint, dab: DabFootprint) -> Double { dab.stampCoverage(p) }

    static func pickup(at center: CGPoint, radius: Double, sample: (CGPoint) -> SIMD4<Float>) -> SIMD4<Float> {
        let weights: [Double] = [1, 0.7, 0.32]
        var value = sample(center)
        var weight = Float(1)
        for ring in 1...2 {
            let distance = radius * (ring == 1 ? 0.36 : 0.77)
            let factor = Float(weights[ring])
            for spoke in 0..<8 {
                let theta = Double(spoke) * .pi/4
                let p = CGPoint(x:center.x+cos(theta)*distance,y:center.y+sin(theta)*distance)
                value += sample(p)*factor
                weight += factor
            }
        }
        return value/weight
    }
}

func makeBrushEngine(_ kind: StrokeEngine) -> any BrushEngine {
    switch kind {
    case .pixel: PixelEngine()
    case .smudge: ColorSmudgeEngine()
    case .bristle: BristleEngine()
    case .airbrush: AirbrushEngine()
    case .eraser: EraserEngine()
    case .pencil: PencilEngine()
    case .watercolor: WatercolorEngine()
    case .impasto: ImpastoEngine()
    case .sketch: SketchEngine()
    case .hatching: HatchingEngine()
    case .spray: SprayEngine()
    }
}
