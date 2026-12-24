import Foundation

/// The outputs of the device this app runs on: `OutputBank` on a Mac, `PhoneOutput` on an iPhone.
protocol SpeakerOutputs: AnyObject, Sendable {
    /// Opens, closes and adjusts outputs to match what the leader asked for.
    func apply(_ plans: [OutputPlan])
    /// Nil while there is no clock to play by.
    func setClockMap(_ map: ClockMap?)
    /// Called from one thread.
    func ingest(_ header: AudioChunkHeader, _ samples: UnsafeBufferPointer<Float>)
    func play(_ chirp: ChirpCommand)
    /// Records with this device's microphone, if it can.
    func listen(_ command: ListenCommand, toLocalNs: @Sendable (Int64) -> Int64) async -> ChirpReport
    var statuses: [OutputStatus] { get }
    /// Every output a speaker could be on.
    var devices: [OutputDevice] { get }
    func stop()
}
