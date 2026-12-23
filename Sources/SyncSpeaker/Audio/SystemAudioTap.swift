import CDSP
import CoreAudio
import Foundation

/// Captures everything the Mac plays (AirPlay Receiver, Music.app, …) except this process, and mutes
/// it at the hardware so the only audible output is our synchronized playout.
///
/// Requires macOS 14.4+, `NSAudioCaptureUsageDescription`, and the user's "System Audio Recording" grant.
final class SystemAudioTap: @unchecked Sendable {
    static let maxBlockFrames = 4096

    private(set) var sampleRate = 0.0
    var droppedBlocks: Int { Int(ss_block_fifo_dropped(fifo)) }

    /// Filled on the IO thread; drain with `pop`.
    private let fifo = ss_block_fifo_create(Int32(maxBlockFrames), 512)!
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: maxBlockFrames * 2)
    private var tap = AudioObjectID.unknown
    private var aggregate = AudioObjectID.unknown
    private var procID: AudioDeviceIOProcID?

    deinit {
        stop()
        ss_block_fifo_destroy(fifo)
        scratch.deallocate()
    }

    func start() throws {
        guard procID == nil else { return }
        // Exclude ourselves so our own playout is never re-captured.
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: AudioObjectID.currentProcess().map { [$0] } ?? [])
        description.uuid = UUID()
        description.name = "SyncSpeaker Capture"
        description.isPrivate = true
        description.muteBehavior = .muted
        try check(AudioHardwareCreateProcessTap(description, &tap), "AudioHardwareCreateProcessTap")

        do {
            let format = try tap.get(kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())
            guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  format.mBitsPerChannel == 32 else {
                throw AudioError("Unsupported tap format: \(format)")
            }
            sampleRate = format.mSampleRate

            let outputUID = try AudioObjectID.defaultOutput().getString(kAudioDevicePropertyDeviceUID)
            let settings: [String: Any] = [
                kAudioAggregateDeviceNameKey: "SyncSpeaker Tap",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                ]],
            ]
            try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregate), "AudioHardwareCreateAggregateDevice")

            let (fifo, scratch) = (fifo, scratch)
            try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregate, nil) { _, input, inputTime, _, _ in
                Self.ioBlock(input: input, time: inputTime, fifo: fifo, scratch: scratch)
            }, "AudioDeviceCreateIOProcIDWithBlock")
            try check(AudioDeviceStart(aggregate, procID), "AudioDeviceStart(tap)")
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let procID {
            AudioDeviceStop(aggregate, procID)
            AudioDeviceDestroyIOProcID(aggregate, procID)
        }
        procID = nil
        if aggregate != .unknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        aggregate = .unknown
        if tap != .unknown { AudioHardwareDestroyProcessTap(tap) }
        tap = .unknown
    }

    /// Consumer side: copies the next captured block (interleaved stereo) into `buffer`, which must hold `maxBlockFrames`.
    /// Returns (frames, host time of the first frame in ns) or nil when empty.
    func pop(into buffer: UnsafeMutablePointer<Float>) -> (frames: Int, hostNs: Int64)? {
        var host: Int64 = 0
        let n = ss_block_fifo_pop(fifo, &host, buffer, Int32(Self.maxBlockFrames))
        return n < 0 ? nil : (Int(n), host)
    }

    // Runs on the HAL IO thread: no allocation, no locks, no Swift object access.
    private static func ioBlock(input: UnsafePointer<AudioBufferList>, time: UnsafePointer<AudioTimeStamp>,
                                fifo: OpaquePointer, scratch: UnsafeMutablePointer<Float>) {
        guard let hostNs = time.pointee.hostNs else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = buffers.first, first.mNumberChannels > 0,
              let left = first.mData?.assumingMemoryBound(to: Float.self) else { return }

        // One interleaved buffer, or one buffer per channel.
        let interleaved = buffers.count == 1
        let ch = interleaved ? Int(first.mNumberChannels) : 1
        let frames = min(Int(first.mDataByteSize) / (4 * ch), maxBlockFrames)
        if interleaved, ch == 2 {
            ss_block_fifo_push(fifo, hostNs, left, Int32(frames))
            return
        }
        let right = interleaved ? left + min(1, ch - 1) : buffers[1].mData?.assumingMemoryBound(to: Float.self) ?? left
        for f in 0..<frames {
            scratch[f * 2] = left[f * ch]
            scratch[f * 2 + 1] = right[f * ch]
        }
        ss_block_fifo_push(fifo, hostNs, scratch, Int32(frames))
    }
}
