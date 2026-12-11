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
