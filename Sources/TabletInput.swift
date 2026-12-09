import AppKit

struct TabletPoint: Equatable {
    let device: Int
    let sample: PenSample

    init(device: Int, point: CGPoint, pressure: Double, tilt: CGVector, time: TimeInterval) {
        self.device = device
        sample = PenSample(point: point, pressure: pressure.isFinite ? brushUnit(pressure) : 0,
            tilt: CGVector(dx: Self.axis(tilt.dx), dy: Self.axis(tilt.dy)), time: time)
    }

    private static func axis(_ value: Double) -> Double {
        value.isFinite ? max(-1, min(1, value)) : 0
    }
}

struct TabletInput {
    private var devices: [Int: NSEvent.PointingDeviceType] = [:]
    private(set) var contactDevice: Int?
    private(set) var lastContact: PenSample?
    private var lastPoint: TabletPoint?
    private(set) var sampleCount = 0
    private(set) var low = 1.0
    private(set) var high = 0.0
    private(set) var tiltPeak = 0.0
    private(set) var lastTool = NSEvent.PointingDeviceType.unknown

    mutating func proximity(device: Int, enters: Bool, tool: NSEvent.PointingDeviceType) {
        if enters { devices[device] = tool }
        else {
            devices.removeValue(forKey: device)
            if lastPoint?.device == device { lastPoint = nil }
        }
        lastTool = tool
    }

    var inProximity: Bool { !devices.isEmpty }

    mutating func observe(_ point: TabletPoint) {
        lastPoint = point
        lastTool = devices[point.device] ?? .pen
    }

    func associatedPoint(at point: CGPoint, time: TimeInterval, tolerance: Double) -> TabletPoint? {
        guard let lastPoint, lastPoint.sample.pressure > 0,
              abs(time - lastPoint.sample.time) <= 0.008,
              hypot(point.x - lastPoint.sample.point.x, point.y - lastPoint.sample.point.y) <= tolerance else { return nil }
        return lastPoint
    }

    mutating func begin(_ point: TabletPoint) -> Bool {
        observe(point)
        contactDevice = point.device
        lastContact = nil
        _ = advance(point)
        return devices[point.device] == .eraser
    }

    mutating func advance(_ point: TabletPoint) -> PenSample? {
        let sample = point.sample
        guard point.device == contactDevice, sample.pressure > 0 else { return nil }
        if let previous = lastContact {
            let elapsed = sample.time - previous.time
            guard elapsed >= 0 else { return nil }
            if elapsed < 0.002 && sample.point == previous.point && sample.pressure == previous.pressure &&
                sample.tilt == previous.tilt { return nil }
        }
        lastContact = sample
        sampleCount += 1
        low = min(low, sample.pressure)
        high = max(high, sample.pressure)
        tiltPeak = max(tiltPeak, brushUnit(hypot(sample.tilt.dx, sample.tilt.dy)))
        return sample
    }

    mutating func end() {
        contactDevice = nil
        lastContact = nil
        lastPoint = nil
    }

    mutating func resetReadings() {
        sampleCount = 0; low = 1; high = 0; tiltPeak = 0
    }

    var summary: String {
        let tool = lastTool == .eraser ? "Eraser" : "Pen"
        if sampleCount == 0 { return inProximity ? "\(tool) in range · Touch the canvas to test" : "Tablet input · Bring the pen to the canvas" }
        return "\(tool) · \(sampleCount) samples · Pressure \(Int(low * 100))–\(Int(high * 100))% · Tilt peak \(Int(tiltPeak * 100))%"
    }
}
