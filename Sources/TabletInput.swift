import AppKit

extension PenSample {
    init(engine point: AankaPenPoint) {
        self.init(point:CGPoint(x:point.x,y:point.y),pressure:point.pressure,
                  tilt:CGVector(dx:point.tilt_x,dy:point.tilt_y),time:point.time)
    }

    var enginePoint: AankaPenPoint {
        AankaPenPoint(x:point.x,y:point.y,pressure:pressure,tilt_x:tilt.dx,tilt_y:tilt.dy,time:time)
    }
}

struct TabletPoint: Equatable {
    let device: Int
    let sample: PenSample

    init(device: Int, point: CGPoint, pressure: Double, tilt: CGVector, time: TimeInterval) {
        self.device = device
        let raw = PenSample(point:point,pressure:pressure,tilt:tilt,time:time)
        sample = PenSample(engine:aanka_normalize_pen(raw.enginePoint))
    }
}

struct TabletInput {
    private var devices: [Int: NSEvent.PointingDeviceType] = [:]
    private var contact = AankaTabletContact()
    private var lastPoint: TabletPoint?
    private(set) var lastTool = NSEvent.PointingDeviceType.unknown

    init() { aanka_tablet_reset_readings(&contact) }

    var contactDevice: Int? { contact.active ? Int(contact.device) : nil }
    var lastContact: PenSample? { contact.has_last ? PenSample(engine:contact.last) : nil }
    var sampleCount: Int { Int(contact.count) }
    var low: Double { contact.low }
    var high: Double { contact.high }
    var tiltPeak: Double { contact.tilt_peak }

    mutating func proximity(device: Int, enters: Bool, tool: NSEvent.PointingDeviceType) {
        if enters { devices[device] = tool }
        else {
            devices.removeValue(forKey:device)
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
        guard let lastPoint,aanka_associate_pen(lastPoint.sample.enginePoint,
            AankaPoint(x:point.x,y:point.y),time,tolerance) else { return nil }
        return lastPoint
    }

    mutating func begin(_ point: TabletPoint) -> Bool {
        observe(point)
        aanka_tablet_begin(&contact,Int64(point.device),point.sample.enginePoint)
        return devices[point.device] == .eraser
    }

    mutating func advance(_ point: TabletPoint) -> PenSample? {
        aanka_tablet_advance(&contact,Int64(point.device),point.sample.enginePoint) ? point.sample : nil
    }

    mutating func end() {
        aanka_tablet_end(&contact)
        lastPoint = nil
    }

    mutating func resetReadings() { aanka_tablet_reset_readings(&contact) }

    var summary: String {
        let tool = lastTool == .eraser ? "Eraser" : "Pen"
        if sampleCount == 0 { return inProximity ? "\(tool) in range · Touch the canvas to test" : "Tablet input · Bring the pen to the canvas" }
        return "\(tool) · \(sampleCount) samples · Pressure \(Int(low * 100))–\(Int(high * 100))% · Tilt peak \(Int(tiltPeak * 100))%"
    }
}
