import AVFoundation
import CoreAudio
import Foundation
import Synchronization

/// Records a mono window from the default input device, starting at a given local host time.
/// Used for acoustic calibration, so only relative timing inside the recording matters.
enum MicRecorder {
    /// Records and times both calibration chirps.
    static func chirps(_ command: ListenCommand, toLocalNs: (Int64) -> Int64) async -> ChirpReport {
        var report = ChirpReport(id: command.id)
        do {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw AudioError("microphone access denied") }
            let (recording, rate) = try await record(startHostNs: toLocalNs(command.startClusterNs), seconds: command.seconds)
            guard let (up, down) = MatchedFilter.detectPair(in: recording, sampleRate: rate) else { throw AudioError("no chirps detected") }
            guard up.snr > 8, down.snr > 8 else {
                throw AudioError(String(format: "chirps too quiet (SNR %.0f / %.0f)", up.snr, down.snr))
            }
            (report.up, report.down) = (up.time, down.time)
        } catch {
            report.error = "\(error)"
        }
        return report
    }

    static func record(startHostNs: Int64, seconds: Double) async throws -> (samples: [Float], sampleRate: Double) {
        let device = try AudioObjectID.defaultInput()
        guard device != .unknown else { throw AudioError("No input device") }
        let rate = try device.nominalSampleRate()
        let window = Window(capacity: Int(seconds * rate))

        var procID: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, device, nil) { _, input, inputTime, _, _ in
            window.append(input, time: inputTime, startHostNs: startHostNs, rate: rate)
        }, "AudioDeviceCreateIOProcIDWithBlock(input)")
        guard let procID else { throw AudioError("No IOProc for input device") }
        defer { AudioDeviceDestroyIOProcID(device, procID) }
        try check(AudioDeviceStart(device, procID), "AudioDeviceStart(input)")
        defer { AudioDeviceStop(device, procID) }

        // It never has to start more than a few seconds from now. With a wrong clock it would wait for days.
        let deadline = min(startHostNs, HostClock.nowNs() + 10_000_000_000) + Int64((seconds + 2) * 1e9)
        while window.count.load(ordering: .acquiring) < window.samples.count {
            if HostClock.nowNs() > deadline {
                throw AudioError("Microphone recording timed out (is microphone access granted?)")
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        return (Array(window.samples), rate)
    }

    /// Filled on the IO thread up to its capacity, then read once `count` says it is full.
    private final class Window: @unchecked Sendable {
        let samples: UnsafeMutableBufferPointer<Float>
        let count = Atomic<Int>(0)

        init(capacity: Int) {
            samples = .allocate(capacity: capacity)
            samples.initialize(repeating: 0)
        }

        deinit { samples.deallocate() }

        func append(_ input: UnsafePointer<AudioBufferList>, time: UnsafePointer<AudioTimeStamp>, startHostNs: Int64, rate: Double) {
            guard let hostNs = time.pointee.hostNs else { return }
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = buffers.first, let data = first.mData, first.mNumberChannels > 0 else { return }
            let ch = Int(first.mNumberChannels)
            let src = data.assumingMemoryBound(to: Float.self)
            var n = count.load(ordering: .relaxed)
            for f in 0..<(Int(first.mDataByteSize) / (4 * ch)) where n < samples.count {
                if hostNs + Int64(Double(f) * (1e9 / rate)) < startHostNs { continue }
                samples[n] = src[f * ch] // first channel of the first buffer
                n += 1
            }
            count.store(n, ordering: .releasing)
        }
    }
}
