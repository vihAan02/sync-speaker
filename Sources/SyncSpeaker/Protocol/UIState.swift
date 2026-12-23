import Foundation

/// Snapshot pushed to web and phone clients over `/ws/ui`.
struct UIState: Codable, Equatable {
    struct Speaker: Codable, Equatable {
        var id: SpeakerID
        /// The Mac, phone or TV it belongs to.
        var name: String
        /// The output it plays on, such as "LG TV".
        var device: String?
        var kind: SpeakerKind
        /// False for an added output that isn't available right now.
        var connected: Bool
        /// An output added to a Mac, which can be removed again.
        var removable: Bool
        /// The role the user picked; nil lets the layout decide.
        var chosenRole: SpeakerRole?
        /// Frequency range for `SpeakerRole.band`.
        var band: [Double]
        var level: Double
        var trimMs: Double
        var clock: ClockStats
        var playout: PlayoutStats
        var target: SpeakerRender
    }

    /// A TV, soundbar or other output of a connected Mac that isn't in use yet.
    struct AvailableOutput: Codable, Equatable {
        var host: String
        var hostName: String
        var device: OutputDevice
    }

    /// A sound input of the leader Mac to play from: a line in, a USB sound adapter or an HDMI capture card, with a
    /// console or a TV on it.
    struct SoundInput: Codable, Equatable {
        var uid: String
        var name: String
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
        var channels = 2
        var levelDb = -120.0
        var dropped = 0
        var error: String?
    }

    struct Calibration: Codable, Equatable {
        var status = "idle"
        var message: String?
    }

    var leaderName: String
    /// Where other devices reach this page, best address first.
    var addresses: [String]
    var speakers: [Speaker]
    var availableOutputs: [AvailableOutput]
    /// Connected devices whose SyncSpeaker is a different version.
    var outdated: [String]
    var room: Room
    var spatialMode: SpatialMode
    /// Missing from leaders that don't have it yet.
    var mapMode: Bool?
    var playoutLatencyMs: Double
    /// The latency in use: raised above the setting when a speaker needs longer.
    var effectiveLatencyMs: Double
    var masterVolume: Double
    var music: Music
    var capture: Capture
    /// The sound input being played; nil when it is what the Mac plays.
    var input: SoundInput?
    /// Missing from leaders that don't have it yet.
    var inputs: [SoundInput]?
    var calibration: Calibration
}

/// Commands from web/phone clients over `/ws/ui`.
struct UICommand: Codable {
    var cmd: String
    var action: String?
    var value: Double?
    var text: String?
    var speaker: SpeakerID?
    var band: [Double]?
    /// For `addOutput`, as in `UIState.AvailableOutput`.
    var host: String?
    /// Also the input for `soundInput`; without it, what the Mac plays.
    var device: String?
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
