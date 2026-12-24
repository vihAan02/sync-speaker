import CoreAudio
import Foundation

/// Every output one Mac plays on: its own speakers, plus any TV, soundbar or other device the user added.
final class OutputBank: SpeakerOutputs, @unchecked Sendable {
    /// Devices are opened, moved and closed here, away from the audio and network threads.
    private let queue = DispatchQueue(label: "syncspeaker.outputs", qos: .userInitiated)
    private var timer: DispatchSourceTimer?

    /// Guards everything below.
    private let lock = NSLock()
    private var plans: [OutputPlan] = []
    private var outputs: [String: AudioOutput] = [:]
    private var clockMap: ClockMap?
    private var found: [OutputDevice] = []

    init() {
        // Follow devices as they are plugged in, unplugged, or picked in the Sound menu.
        timer = repeatingTimer(every: 2, on: queue) { [weak self] in self?.connect() }
    }

    func apply(_ plans: [OutputPlan]) {
        let (rewire, removed) = lock.withLock { () -> (Bool, [AudioOutput]) in
            let rewire = plans.map(\.output) != self.plans.map(\.output) || plans.map(\.deviceUID) != self.plans.map(\.deviceUID)
            self.plans = plans
            var kept: [String: AudioOutput] = [:]
            for plan in plans {
                let output = outputs.removeValue(forKey: plan.output) ?? AudioOutput()
                if let clockMap { output.engine.setClockMap(clockMap) }
                output.engine.apply(plan)
                kept[plan.output] = output
            }
            defer { outputs = kept }
            return (rewire, Array(outputs.values))
        }
        guard rewire else { return }
        queue.async {
            removed.forEach { $0.run(on: nil) }
            self.connect()
        }
    }

    /// Waits until the outputs asked for so far are open.
    func settle() {
        queue.sync {}
    }

    func stop() {
        timer?.cancel()
        let all = lock.withLock {
            defer { (plans, outputs) = ([], [:]) }
            return Array(outputs.values)
        }
        queue.sync { all.forEach { $0.run(on: nil) } }
    }

    func setClockMap(_ map: ClockMap) {
        lock.withLock {
            clockMap = map
            outputs.values.forEach { $0.engine.setClockMap(map) }
        }
    }

    func ingest(_ header: AudioChunkHeader, _ samples: UnsafeBufferPointer<Float>) {
        lock.withLock { Array(outputs.values) }.forEach { $0.engine.ingest(header: header, samples: samples) }
    }

    func play(_ chirp: ChirpCommand) {
        lock.withLock { outputs[chirp.output] }?.play(chirp)
    }

    func listen(_ command: ListenCommand, toLocalNs: @Sendable (Int64) -> Int64) async -> ChirpReport {
        await MicRecorder.chirps(command, toLocalNs: toLocalNs)
    }

    var statuses: [OutputStatus] {
        lock.withLock {
            plans.compactMap { plan in
                outputs[plan.output].map { OutputStatus(output: plan.output, device: $0.device, playout: $0.engine.stats()) }
            }
        }
    }

    var devices: [OutputDevice] { lock.withLock { found } }

    /// Puts each output on its device. An output whose device is gone stays silent until it is back, except the main
    /// output, which falls back to the system's default device while no other output is using that.
    private func connect() {
        let present = AudioObjectID.outputs()
        let (plans, outputs) = lock.withLock {
            found = present.map(\.device)
            return (self.plans, self.outputs)
        }
        var taken = Set<AudioObjectID>()
        var main: AudioOutput?
        for plan in plans {
            if let target = present.first(where: { $0.device.uid == plan.deviceUID }), taken.insert(target.id).inserted {
                outputs[plan.output]?.run(on: target)
            } else if plan.output == OutputPlan.main {
                main = outputs[plan.output]
            } else {
                outputs[plan.output]?.run(on: nil)
            }
        }
        if let main {
            let id = Self.defaultOutput(present)
            main.run(on: id.flatMap { id in taken.contains(id) ? nil : Self.describe(id, in: present) })
        }
    }

    /// The system's default output. When that is a virtual surround device used to capture 7.1 sound (such as
    /// BlackHole), the Mac's own speakers instead.
    private static func defaultOutput(_ present: [(id: AudioObjectID, device: OutputDevice)]) -> AudioObjectID? {
        guard let id = try? AudioObjectID.defaultOutput(), id != .unknown else { return nil }
        guard SystemAudioTap.surroundSource == id else { return id }
        return present.first { $0.device.kind == .mac }?.id
    }

    private static func describe(_ id: AudioObjectID,
                                 in present: [(id: AudioObjectID, device: OutputDevice)]) -> (id: AudioObjectID, device: OutputDevice) {
        present.first { $0.id == id } ?? (id, OutputDevice(
            uid: (try? id.getString(kAudioDevicePropertyDeviceUID)) ?? "", name: (try? id.getString(kAudioObjectPropertyName)) ?? "Unknown",
            kind: .mac))
    }
}
