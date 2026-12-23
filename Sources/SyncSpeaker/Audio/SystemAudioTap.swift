import CDSP
import CoreAudio
import Foundation

/// Captures everything the Mac plays (AirPlay Receiver, Music.app, …) except this process, and mutes
/// it at the hardware so the only audible output is our synchronized playout.
///
/// Apps mix down to stereo for a stereo output. When the Mac's output is a virtual device with six or more channels
/// (such as BlackHole 16ch set to 7.1), the tap reads that device's channels instead and keeps the surround sound.
///
/// Requires macOS 14.4+, `NSAudioCaptureUsageDescription`, and the user's "System Audio Recording" grant.
final class SystemAudioTap: @unchecked Sendable {
    static let maxBlockFrames = 4096

    private(set) var sampleRate = 0.0
    /// 2, or 8 in the channel order of `AudioChunkHeader.channels`.
    let channels: Int
    var droppedBlocks: Int { Int(ss_block_fifo_dropped(fifo)) }

    /// Filled on the IO thread; drain with `pop`.
    private let fifo: OpaquePointer
    private let scratch: UnsafeMutablePointer<Float>
    private let source: AudioObjectID
    private var tap = AudioObjectID.unknown
    private var aggregate = AudioObjectID.unknown
    private var procID: AudioDeviceIOProcID?

    init() {
        source = (try? AudioObjectID.defaultOutput()) ?? .unknown
        channels = Self.surroundSource == nil ? 2 : 8
        fifo = ss_block_fifo_create(Int32(channels), Int32(Self.maxBlockFrames), 512)!
        scratch = .allocate(capacity: Self.maxBlockFrames * channels)
    }

    deinit {
        stop()
        ss_block_fifo_destroy(fifo)
        scratch.deallocate()
    }

    /// The Mac's output, if it is a virtual surround device to capture from.
    static var surroundSource: AudioObjectID? {
        guard let device = try? AudioObjectID.defaultOutput(), device.transport == kAudioDeviceTransportTypeVirtual,
              device.outputChannels() >= 6 else { return nil }
        return device
    }

    /// The device it listens through is gone (a TV was unplugged), or the Mac switched to or from surround.
    var isStale: Bool {
        (try? source.get(kAudioDevicePropertyDeviceIsAlive, initial: UInt32(0))) != 1
            || (channels == 8) != (Self.surroundSource != nil)
    }

    func start() throws {
        guard procID == nil else { return }
        // Exclude ourselves so our own playout is never re-captured.
        let ourselves = AudioObjectID.currentProcess().map { [$0] } ?? []
        let sourceUID = try source.getString(kAudioDevicePropertyDeviceUID)
        let description = channels == 2
            ? CATapDescription(stereoGlobalTapButExcludeProcesses: ourselves)
            : CATapDescription(excludingProcesses: ourselves, deviceUID: sourceUID, stream: 0)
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

            let settings: [String: Any] = [
                kAudioAggregateDeviceNameKey: "SyncSpeaker Tap",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: sourceUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: sourceUID]],
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                ]],
            ]
            try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregate), "AudioHardwareCreateAggregateDevice")

            let (fifo, scratch, channels) = (fifo, scratch, channels)
            let order = channels == 2 ? [0, format.mChannelsPerFrame > 1 ? 1 : 0]
                : Self.channelOrder(labels: source.preferredChannelLabels(), tapChannels: Int(format.mChannelsPerFrame))
            try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregate, nil) { _, input, inputTime, _, _ in
                order.withUnsafeBufferPointer {
                    Self.ioBlock(input: input, time: inputTime, fifo: fifo, scratch: scratch, channels: channels, order: $0)
                }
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

    /// Consumer side: copies the next captured block (interleaved) into `buffer`, which must hold `maxBlockFrames`.
    /// Returns (frames, host time of the first frame in ns) or nil when empty.
    func pop(into buffer: UnsafeMutablePointer<Float>) -> (frames: Int, hostNs: Int64)? {
        var host: Int64 = 0
        let n = ss_block_fifo_pop(fifo, &host, buffer, Int32(Self.maxBlockFrames))
        return n < 0 ? nil : (Int(n), host)
    }

    /// Which tap channel feeds each of ours, going by the speaker layout set for the device in Audio MIDI Setup.
    /// 5.1 has no back pair, so its surrounds feed both pairs.
    static func channelOrder(labels: [AudioChannelLabel], tapChannels: Int) -> [Int] {
        let wanted: [[AudioChannelLabel]] = [
            [kAudioChannelLabel_Left], [kAudioChannelLabel_Right], [kAudioChannelLabel_Center], [kAudioChannelLabel_LFEScreen],
            [kAudioChannelLabel_LeftSurround, kAudioChannelLabel_LeftSurroundDirect],
            [kAudioChannelLabel_RightSurround, kAudioChannelLabel_RightSurroundDirect],
            [kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_LeftSurround],
            [kAudioChannelLabel_RearSurroundRight, kAudioChannelLabel_RightSurround],
        ]
        let found = wanted.map { $0.lazy.compactMap(labels.firstIndex).first }
        if found.prefix(6).allSatisfy({ $0 != nil }) { return found.map { $0! } }
        return tapChannels >= 8 ? Array(0..<8) : [0, 1, 2, 3, 4, 5, 4, 5]
    }

    // Runs on the HAL IO thread: no allocation, no locks, no Swift object access.
    private static func ioBlock(input: UnsafePointer<AudioBufferList>, time: UnsafePointer<AudioTimeStamp>, fifo: OpaquePointer,
                                scratch: UnsafeMutablePointer<Float>, channels: Int, order: UnsafeBufferPointer<Int>) {
        guard let hostNs = time.pointee.hostNs else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = buffers.first, first.mNumberChannels > 0,
              let data = first.mData?.assumingMemoryBound(to: Float.self) else { return }

        // One interleaved buffer, or one buffer per channel.
        let interleaved = buffers.count == 1
        let stride = interleaved ? Int(first.mNumberChannels) : 1
        let frames = min(Int(first.mDataByteSize) / (4 * stride), maxBlockFrames)
        if interleaved, stride == channels, order.indices.allSatisfy({ order[$0] == $0 }) {
            ss_block_fifo_push(fifo, hostNs, data, Int32(frames))
            return
        }
        for c in 0..<channels {
            let from = order[c]
            let samples = interleaved
                ? (from < stride ? data + from : nil)
                : (from < buffers.count ? buffers[from].mData?.assumingMemoryBound(to: Float.self) : nil)
            for f in 0..<frames { scratch[f * channels + c] = samples?[f * stride] ?? 0 }
        }
        ss_block_fifo_push(fifo, hostNs, scratch, Int32(frames))
    }
}
