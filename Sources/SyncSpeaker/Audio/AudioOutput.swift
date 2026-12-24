import CoreAudio
import Foundation
import Synchronization

/// Plays one `PlayoutEngine` on one output device.
final class AudioOutput: @unchecked Sendable {
    let engine = PlayoutEngine()

    /// The device it is playing on, or nil.
    var device: OutputDevice? { current.withLock { $0?.device } }

    private let current = Mutex<(id: AudioObjectID, device: OutputDevice, sampleRate: Double, procID: AudioDeviceIOProcID)?>(nil)

    deinit { run(on: nil) }

    /// Moves to another device, or stops when it is nil. Does nothing if it already plays there at the same rate.
    /// Call from one thread; opening a device such as a Bluetooth speaker can take a second.
    func run(on target: (id: AudioObjectID, device: OutputDevice)?) {
        let rate = target.flatMap { try? $0.id.nominalSampleRate() } ?? 0
        if let playing = current.withLock({ $0 }) {
            if playing.id == target?.id, playing.sampleRate == rate { return }
            current.withLock { $0 = nil }
            AudioDeviceStop(playing.id, playing.procID)
            AudioDeviceDestroyIOProcID(playing.id, playing.procID)
        }
        guard let target, rate > 0 else { return }
        engine.setOutputLatency(seconds: target.id.outputLatency())

        let renderer = engine.renderer
        var procID: AudioDeviceIOProcID?
        let created = AudioDeviceCreateIOProcIDWithBlock(&procID, target.id, nil) { _, _, _, output, outputTime in
            renderer.render(into: output, at: outputTime.pointee, sampleRate: rate)
        }
        guard created == noErr, let procID else { return }
        guard AudioDeviceStart(target.id, procID) == noErr else {
            AudioDeviceDestroyIOProcID(target.id, procID)
            return
        }
        current.withLock { $0 = (target.id, target.device, rate, procID) }
    }

    func play(_ chirp: ChirpCommand) {
        guard let rate = current.withLock({ $0?.sampleRate }) else { return }
        engine.scheduleOverlay(Chirp.samples(up: chirp.up, sampleRate: rate, amplitude: 0.35), sampleRate: rate,
                               startClusterNs: chirp.startClusterNs)
    }
}
