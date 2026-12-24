import CoreAudio
import Foundation
import Testing
@testable import SyncSpeaker

struct SoundInputTests {
    /// Hands `buffers` (one array of interleaved samples per device buffer) to a queue the way Core Audio does.
    private func capture(_ buffers: [(channels: Int, samples: [Float])], order: [Int], valid: Bool = true) -> (samples: [Float], hostNs: Int64)? {
        let queue = BlockQueue(channels: order.count)
        let list = AudioBufferList.allocate(maximumBuffers: buffers.count)
        defer { list.forEach { $0.mData?.deallocate() }; free(list.unsafeMutablePointer) }
        for (i, buffer) in buffers.enumerated() {
            let data = UnsafeMutablePointer<Float>.allocate(capacity: buffer.samples.count)
            data.initialize(from: buffer.samples, count: buffer.samples.count)
            list[i] = AudioBuffer(mNumberChannels: UInt32(buffer.channels), mDataByteSize: UInt32(buffer.samples.count * 4), mData: data)
        }
        var time = AudioTimeStamp()
        time.mHostTime = 5_000_000
        time.mFlags = valid ? .hostTimeValid : []
        order.withUnsafeBufferPointer { queue.writer.push(list.unsafePointer, at: time, order: $0) }

        let out = UnsafeMutablePointer<Float>.allocate(capacity: BlockQueue.maxFrames * order.count)
        defer { out.deallocate() }
        guard let block = queue.pop(into: out) else { return nil }
        #expect(queue.pop(into: out) == nil)
        return (Array(UnsafeBufferPointer(start: out, count: block.frames * order.count)), block.hostNs)
    }

    @Test func readsEveryDeviceLayout() throws {
        let stereo = try #require(capture([(2, [1, 2, 3, 4])], order: [0, 1]))
        #expect(stereo.samples == [1, 2, 3, 4])
        #expect(stereo.hostNs == HostClock.ns(hostTime: 5_000_000))
        // Mono plays on both sides.
        #expect(capture([(1, [1, 2, 3])], order: [0, 0])?.samples == [1, 1, 2, 2, 3, 3])
        // One buffer per channel.
        #expect(capture([(1, [1, 2]), (1, [3, 4])], order: [0, 1])?.samples == [1, 3, 2, 4])
        // Only the first two of many channels.
        #expect(capture([(4, [1, 2, 3, 4, 5, 6, 7, 8])], order: [0, 1])?.samples == [1, 2, 5, 6])
        // A channel that isn't there is silent.
        #expect(capture([(1, [1, 2])], order: [0, 1])?.samples == [1, 0, 2, 0])
    }

    @Test func dropsBlocksWithoutATime() {
        #expect(capture([(2, [1, 2])], order: [0, 1], valid: false) == nil)
    }

    @Test func sourceNames() {
        #expect(LeaderSource.Kind(name: "tap") == .systemTap)
        #expect(LeaderSource.Kind(name: "tone") == .testTone)
        #expect(LeaderSource.Kind(name: "tone71") == .surroundTone)
        // A typo must never fall back to capturing what the Mac plays.
        #expect(LeaderSource.Kind(name: "no such input") == nil)
        #expect(LeaderSource.Kind.systemTap.input == nil)
        let input = UIState.SoundInput(uid: "x", name: "Game capture")
        #expect(LeaderSource.Kind.input(input).input == input)
    }

    /// The leader listens to the Mac through a combined device of its own, which must not be offered as an input. This one
    /// is made the same way, from the Mac's default input, and never started.
    @Test(.enabled(if: (try? AudioObjectID.defaultInput()).map { $0 != .unknown } == true))
    func combinedDevicesAreNotInputs() throws {
        let part = try AudioObjectID.defaultInput().getString(kAudioDevicePropertyDeviceUID), uid = UUID().uuidString
        var device = AudioObjectID.unknown
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "SyncSpeaker Test", kAudioAggregateDeviceUIDKey: uid, kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: part]],
        ]
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "AudioHardwareCreateAggregateDevice")
        defer { AudioHardwareDestroyAggregateDevice(device) }
        for _ in 0..<100 where device.channels(kAudioObjectPropertyScopeInput) == 0 { usleep(10_000) }
        #expect(device.channels(kAudioObjectPropertyScopeInput) > 0)
        #expect(!AudioObjectID.inputs().contains { $0.input.uid == uid })
    }

    /// A missing input is an error that names it, and never opens anything else.
    @Test func missingInputFailsByName() {
        let input = DeviceInput(UIState.SoundInput(uid: "no-such-device", name: "Game capture"))
        #expect { try input.start() } throws: { "\($0)".contains("Game capture") }
        #expect(input.isStale)
    }
}
