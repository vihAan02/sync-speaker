import Foundation

enum SyncConstants {
    /// Bonjour service advertised by the leader's link listener. TXT: role, http, host.
    static let bonjourType = "_syncspeaker._tcp"
    static let linkPort: UInt16 = 47810
    static let clockPort: UInt16 = 47811
    static let httpPort: UInt16 = 8080

    static let defaultPlayoutLatencyMs = 300.0
    static let speedOfSound = 343.0
}

enum NodeRole: String, Codable {
    case leader, follower
}

/// v1 supports exactly two speakers: the leader is A, the follower is B.
enum SpeakerID: String, Codable, CodingKeyRepresentable, CaseIterable {
    case a = "A"
    case b = "B"
}

enum SpatialMode: String, Codable {
    case off, sweetSpot
}

/// Horizontal-plane vector in ARKit world coordinates (x right, z toward the viewer at session start).
struct Vec2: Codable, Equatable {
    var x: Double
    var z: Double
}
