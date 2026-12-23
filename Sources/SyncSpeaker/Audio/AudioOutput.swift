import CDSP
import CoreAudio
import Foundation

/// Plays a node's `PlayoutEngine` on the default output device. Every channel of the device gets the node's mono feed.
final class AudioOutput: @unchecked Sendable {
    let engine = PlayoutEngine()
    private(set) var deviceName = ""
    private(set) var sampleRate = 48_000.0

    private static let maxFrames = 8192
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
    private var device = AudioObjectID.unknown
    private var procID: AudioDeviceIOProcID?

    deinit {
        stop()
        scratch.deallocate()
    }

    func start() throws {
        guard procID == nil else { return }
        let device = try AudioObjectID.defaultOutput()
        let rate = try device.nominalSampleRate()
        guard rate > 0 else { throw AudioError("Output device has no sample rate") }
        self.device = device
        deviceName = (try? device.getString(kAudioObjectPropertyName)) ?? "Unknown"
        sampleRate = rate
        engine.setOutputLatency(seconds: device.outputLatency())

        let (playout, scratch) = (engine.playout, scratch)
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, device, nil) { _, _, _, output, outputTime in
            Self.ioBlock(output: output, time: outputTime, playout: playout, scratch: scratch, sampleRate: rate)
        }, "AudioDeviceCreateIOProcIDWithBlock(output)")
        do {
            try check(AudioDeviceStart(device, procID), "AudioDeviceStart(output)")
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        guard let procID else { return }
        AudioDeviceStop(device, procID)
        AudioDeviceDestroyIOProcID(device, procID)
        self.procID = nil
    }

    /// Restarts when the user switches the default output device or its sample rate.
    func restartIfDeviceChanged() {
        guard procID != nil, let current = try? AudioObjectID.defaultOutput(),
              current != device || (try? current.nominalSampleRate()) != sampleRate else { return }
        stop()
        try? start()
    }

    // Runs on the HAL IO thread: no allocation, no locks, no Swift object access.
    private static func ioBlock(output: UnsafeMutablePointer<AudioBufferList>, time: UnsafePointer<AudioTimeStamp>,
                                playout: OpaquePointer, scratch: UnsafeMutablePointer<Float>, sampleRate: Double) {
        let buffers = UnsafeMutableAudioBufferListPointer(output)
        guard let first = buffers.first, first.mNumberChannels > 0 else { return }
        let frames = min(Int(first.mDataByteSize) / (4 * Int(first.mNumberChannels)), maxFrames)
        guard let hostNs = time.pointee.hostNs else {
            for b in buffers { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
            return
        }
        ss_playout_render(playout, hostNs, scratch, Int32(frames), sampleRate)
        for b in buffers {
            guard let data = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let ch = Int(b.mNumberChannels)
            for f in 0..<frames {
                for c in 0..<ch { data[f * ch + c] = scratch[f] }
            }
        }
    }
}
