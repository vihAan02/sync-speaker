import Foundation

/// Snapshot pushed to web and phone clients over `/ws/ui`.
struct UIState: Codable, Equatable {
    struct Node: Codable, Equatable {
        var speaker: SpeakerID
        var name: String
        var role: NodeRole
        var connected = true
        var clock: ClockStats
        var playout: PlayoutStats
        var target: SpeakerRender
    }

    struct Room: Codable, Equatable {
        var speakers: [SpeakerID: Vec2]
        var listener: Vec2?
        var head: Vec2?
        var forward: Vec2?
        var locked: Bool
        var tracking: String
        var poseAgeMs: Double?
        var anchored: Bool
    }

    struct Music: Codable, Equatable {
        var running = false
        var state = "stopped"
        var name: String?
        var artist: String?
        var album: String?
        var duration: Double?
        var position: Double?
        var volume: Int?
    }

    struct Capture: Codable, Equatable {
        var active = false
        var sampleRate = 0.0
        var levelDb = -120.0
        var dropped = 0
        var error: String?
    }

    struct Calibration: Codable, Equatable {
        var status = "idle"
        var message: String?
        var baselineMeters: Double?
        var residualMs: Double?
    }

    var leaderName: String
    var nodes: [Node]
    var room: Room
    var spatialMode: SpatialMode
    var playoutLatencyMs: Double
    var masterVolume: Double
    var music: Music
    var capture: Capture
    var calibration: Calibration
}

/// Commands from web/phone clients over `/ws/ui`.
struct UICommand: Codable {
    var cmd: String
    var action: String?
    var value: Double?
    var text: String?
}

struct LibraryTrack: Codable, Equatable {
    var id: String
    var name: String
    var artist: String
    var album: String
}

/// Non-state replies sent to a single `/ws/ui` client.
enum UIReply: Codable {
    case playlists([String])
    case searchResults(query: String, tracks: [LibraryTrack])
    case error(String)
}
