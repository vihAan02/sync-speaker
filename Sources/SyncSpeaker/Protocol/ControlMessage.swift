import Foundation

/// JSON messages on the leader↔follower link.
enum ControlMessage: Codable, Equatable {
    // Follower → leader
    case hello(NodeHello)
    case status(NodeStatus)
    case heard(ChirpReport)
    // Leader → follower
    case play([OutputPlan])
    case chirp(ChirpCommand)
    case listen(ListenCommand)
}

struct NodeHello: Codable, Equatable {
    /// Stays the same between launches, so the leader remembers this device's role and timing.
    var nodeID: String
    var name: String
    var kind: SpeakerKind?
    var version = SyncConstants.linkVersion
}

struct ClockStats: Codable, Equatable {
    var offsetMs = 0.0
    var jitterMs = 0.0
    var rttMs = 0.0
    var skewPpm = 0.0
    var samples = 0

    /// Good enough to measure by. A new clock map takes about 15 s to get there.
    var isSettled: Bool { samples >= 12 }
}

struct PlayoutStats: Codable, Equatable {
    var locked = false
    var errorMs = 0.0
    var ratioPpm = 0.0
    var bufferMs = 0.0
    var delayMs = 0.0
    var gain = 1.0
    var peakDb = -120.0
    var underruns = 0
    var resyncs = 0
    var outputLatencyMs = 0.0
    var trimMs = 0.0
}

struct NodeStatus: Codable, Equatable {
    var clock: ClockStats
    var outputs: [OutputStatus]
    /// Every output this device could play on.
    var devices: [OutputDevice]
}

/// Plays one chirp on an output. The two directions can be told apart in one recording.
struct ChirpCommand: Codable, Equatable {
    var output: String
    var up: Bool
    var startClusterNs: Int64
}

/// Records with the device's microphone and reports when each chirp arrived.
struct ListenCommand: Codable, Equatable {
    var id: UInt64
    var startClusterNs: Int64
    var seconds: Double
}

/// Arrival times in seconds from the start of the recording.
struct ChirpReport: Codable, Equatable {
    var id: UInt64
    var up: Double?
    var down: Double?
    var error: String?
}

/// Messages between the leader and a browser used as a speaker (`/ws/speaker`), next to binary audio chunks.
enum BrowserMessage: Codable, Equatable {
    // Browser → leader. The first message is `hello`.
    case hello(NodeHello)
    case ping(t1: Double)
    case status(clock: ClockStats, playout: PlayoutStats)
    // Leader → browser
    case pong(t1: Double, t2: Int64, t3: Int64)
    case play(OutputPlan)
    case chirp(ChirpCommand)
}
