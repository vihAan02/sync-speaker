import AVFoundation
import CoreAudio

/// Captures a sound input.
final class DeviceInput: SoundCapture, @unchecked Sendable {
    let channels = 2
    private(set) var sampleRate = 0.0
    var droppedBlocks: Int { queue.dropped }

    private let input: UIState.SoundInput
    private let queue = BlockQueue(channels: 2)
    private var device = AudioObjectID.unknown
    private var procID: AudioDeviceIOProcID?

    /// Asks once; the leader keeps trying until there is an answer.
    private static let permissionRequest: Void = AVCaptureDevice.requestAccess(for: .audio) { _ in }

    init(_ input: UIState.SoundInput) {
        self.input = input
    }

    deinit { stop() }

    /// It was unplugged, or switched to another sample rate.
    var isStale: Bool {
        (try? device.get(kAudioDevicePropertyDeviceIsAlive, initial: UInt32(0))) != 1 || (try? device.nominalSampleRate()) != sampleRate
    }

    func start() throws {
        // To macOS every sound input is a microphone.
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            _ = Self.permissionRequest
            throw AudioError("To play from \(input.name), allow SyncSpeaker to use the microphone on the Mac")
        default:
            throw AudioError("To play from \(input.name), allow SyncSpeaker under System Settings › Privacy & Security › Microphone")
        }
        guard let found = AudioObjectID.inputs().first(where: { $0.input.uid == input.uid }) else {
            throw AudioError("\(input.name) isn't connected")
        }
        device = found.id
        sampleRate = try device.nominalSampleRate()
        // Small blocks arrive sooner. Not every device allows it.
        try? device.set(kAudioDevicePropertyBufferFrameSize, to: UInt32(256))

        // Mono plays on both sides. Of a device with many inputs, the first two are used.
        let (writer, order) = (queue.writer, device.channels(kAudioObjectPropertyScopeInput) == 1 ? [0, 0] : [0, 1])
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, device, nil) { _, input, inputTime, _, _ in
            order.withUnsafeBufferPointer { writer.push(input, at: inputTime.pointee, order: $0) }
        }, "AudioDeviceCreateIOProcIDWithBlock(input)")
        try check(AudioDeviceStart(device, procID), "AudioDeviceStart(input)")
    }

    func stop() {
        guard let procID else { return }
        AudioDeviceStop(device, procID)
        AudioDeviceDestroyIOProcID(device, procID)
        self.procID = nil
    }

    func pop(into buffer: UnsafeMutablePointer<Float>) -> (frames: Int, hostNs: Int64)? { queue.pop(into: buffer) }
}
