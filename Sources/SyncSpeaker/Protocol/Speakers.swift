import Foundation

/// A speaker's letter. The leader Mac is A; the others get the next free letter as they join.
struct SpeakerID: RawRepresentable, Codable, Hashable, Comparable, CodingKeyRepresentable {
    var rawValue: String

    static let a = SpeakerID(rawValue: "A")
    static let b = SpeakerID(rawValue: "B")
    static let all = (UInt8(ascii: "A")...UInt8(ascii: "Z")).map { SpeakerID(rawValue: String(UnicodeScalar($0))) }

    static func < (a: SpeakerID, b: SpeakerID) -> Bool { a.rawValue < b.rawValue }
}

enum SpeakerKind: String, Codable {
    case mac, phone, tablet, computer
    /// A TV or display: over HDMI from a Mac, or a smart TV's own browser.
    case tv
    /// A soundbar, Bluetooth, USB or AirPlay speaker connected to a Mac.
    case speaker

    /// Whether it can show its map mode target.
    var hasScreen: Bool { self != .speaker }
}

/// What a speaker plays.
enum SpeakerRole: String, Codable, CaseIterable {
    /// The whole mix, left and right, from the device's own pair of speakers.
    case stereo
    case mono
    case left, right, center, sideLeft, sideRight, backLeft, backRight, subwoofer
    /// Sudden sounds only (hits, clicks, explosions), like the speaker in a game controller.
    case effects
    /// Only the chosen frequency range.
    case band

    /// Mirrored by `web/src/roles.ts`.
    var name: String {
        switch self {
        case .stereo: "Everything (stereo)"
        case .mono: "Everything (mono)"
        case .left: "Front left"
        case .right: "Front right"
        case .center: "Center"
        case .sideLeft: "Side left"
        case .sideRight: "Side right"
        case .backLeft: "Back left"
        case .backRight: "Back right"
        case .subwoofer: "Bass only"
        case .effects: "Sound effects only"
        case .band: "Chosen frequencies"
        }
    }

    /// For small labels.
    var shortName: String {
        switch self {
        case .stereo: "Stereo"
        case .mono: "Mono"
        case .left: "Left"
        case .right: "Right"
        case .subwoofer: "Bass"
        case .effects: "Effects"
        case .band: "Band"
        case .center: "Center"
        case .sideLeft: "Side L"
        case .sideRight: "Side R"
        case .backLeft: "Back L"
        case .backRight: "Back R"
        }
    }
}

/// What a speaker is asked to play right now.
struct SpeakerRender: Codable, Equatable {
    var role = SpeakerRole.stereo
    var delaySeconds = 0.0
    var gain = 1.0
    /// Weight of each stream channel in the device's left and right output.
    var mix: [[Double]] = [[1, 0], [0, 1]]
    var lowHz: Double?
    var highHz: Double?
    /// 1 lets only sudden sounds through.
    var punch = 0.0
}

/// One output of a device that joined, and what to play on it.
struct OutputPlan: Codable, Equatable {
    /// `OutputPlan.main`, or the UID of an extra output such as a TV or soundbar.
    var output: String
    var letter: SpeakerID?
    /// The Core Audio device to use; nil follows the system's default output.
    var deviceUID: String?
    var render: SpeakerRender
    var volume: Double
    /// Real-world output latency beyond what the device reports, from calibration or set by hand.
    var trimSeconds: Double
    /// Set while the speaker should show its target for the iPhone's camera.
    var mapMode: Bool?

    static let main = "main"
}

struct OutputStatus: Codable, Equatable {
    var output: String
    /// Nil while the output isn't available, such as a TV that is unplugged.
    var device: OutputDevice?
    var playout: PlayoutStats
}

/// An output a Mac could play on.
struct OutputDevice: Codable, Equatable {
    var uid: String
    var name: String
    var kind: SpeakerKind
}
