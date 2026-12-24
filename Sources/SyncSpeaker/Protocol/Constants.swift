import Foundation

enum SyncConstants {
    /// Bonjour service advertised by the leader's link listener. TXT: role, id, http, host.
    static let bonjourType = "_syncspeaker._tcp"
    /// Advertised by the leader's clock listener, only so that macOS accepts pings over peer-to-peer Wi-Fi.
    static let clockBonjourType = "_syncspeaker._udp"
    static let linkPort: UInt16 = 47810
    static let clockPort: UInt16 = 47811
    static let httpPort: UInt16 = 8080
    /// Devices on a different version of the leader's link messages are asked to update.
    static let linkVersion = 2

    static let defaultPlayoutLatencyMs = 300.0
    static let playoutLatencyRangeMs = 40.0...3_000.0
    static let speedOfSound = 343.0
}

enum NodeRole: String, Codable {
    case leader, follower
}

enum SpatialMode: String, Codable {
    case off, sweetSpot
}

/// Horizontal-plane vector in ARKit world coordinates (x right, z toward the viewer at session start).
struct Vec2: Codable, Equatable {
    var x: Double
    var z: Double
}
