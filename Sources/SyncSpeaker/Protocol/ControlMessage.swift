import Foundation

/// JSON messages on the leader↔follower link.
enum ControlMessage: Codable, Equatable {
    case hello(NodeHello)
    case status(NodeStatus)
    case renderPlan(SpeakerRender)
    case settings(NodeSettings)
    case calibrate(CalibrationCommand)
    case calibrationResult(CalibrationReport)
}

struct NodeHello: Codable, Equatable {
    var nodeID: String
    var name: String
    var role: NodeRole
    var version = 1
}

struct ClockStats: Codable, Equatable {
    var offsetMs = 0.0
    var jitterMs = 0.0
    var rttMs = 0.0
    var skewPpm = 0.0
    var samples = 0
}

struct PlayoutStats: Codable, Equatable {
    var locked = false
    var errorMs = 0.0
    var ratioPpm = 0.0
    var bufferMs = 0.0
    var delayMs = 0.0
    var gain = 1.0
    var mixL = 0.5
    var mixR = 0.5
    var peakDb = -120.0
    var underruns = 0
    var resyncs = 0
    var outputLatencyMs = 0.0
    var trimMs = 0.0
}

struct NodeStatus: Codable, Equatable {
    var nodeID: String
    var name: String
    var role: NodeRole
    var clock: ClockStats
    var playout: PlayoutStats
}

/// Per-speaker render targets computed by the leader's planner.
struct SpeakerRender: Codable, Equatable {
    enum Channel: String, Codable { case left = "L", right = "R", mono }

    var delaySeconds = 0.0
    var gain = 1.0
    var channel = Channel.mono
}

struct NodeSettings: Codable, Equatable {
    var masterVolume: Double
    /// Extra real-world output latency of the receiving node, measured by acoustic calibration.
    var trimSeconds: Double
}

/// Both nodes record `[recordStartClusterNs, +recordSeconds]` and play their chirp at `chirpStartClusterNs`.
struct CalibrationCommand: Codable, Equatable {
    var id: UInt64
    var recordStartClusterNs: Int64
    var recordSeconds: Double
    /// Chirp start per speaker, in cluster time.
    var chirpStartClusterNs: [SpeakerID: Int64]
}

/// Arrival times of each speaker's chirp inside one node's own recording (seconds from recording start).
struct CalibrationReport: Codable, Equatable {
    var id: UInt64
    var speaker: SpeakerID
    var arrivals: [SpeakerID: Double] = [:]
    var error: String?
}
