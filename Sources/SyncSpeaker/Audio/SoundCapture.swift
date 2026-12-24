import CDSP
import CoreAudio

/// Where the leader's sound comes from, as blocks of samples that say when they were captured.
protocol SoundCapture: AnyObject, Sendable {
    /// Known once started.
    var sampleRate: Double { get }
    /// 2, or 8 in the channel order of `AudioChunkHeader.channels`.
    var channels: Int { get }
    var droppedBlocks: Int { get }
    /// What it captures from is gone or has changed, so it has to be opened again.
    var isStale: Bool { get }
    func start() throws
    func stop()
    /// Copies the next block (interleaved) into `buffer`, which must hold `BlockQueue.maxFrames`.
    /// Returns (frames, host time of the first frame in ns) or nil when there is none yet.
    func pop(into buffer: UnsafeMutablePointer<Float>) -> (frames: Int, hostNs: Int64)?
}

/// Carries captured blocks from the audio thread to the one that sends them on.
final class BlockQueue: @unchecked Sendable {
    static let maxFrames = 4096

    let channels: Int
    let writer: Writer

    init(channels: Int) {
        self.channels = channels
        writer = Writer(fifo: ss_block_fifo_create(Int32(channels), Int32(Self.maxFrames), 512)!,
                        scratch: .allocate(capacity: Self.maxFrames * channels), channels: channels)
    }

    deinit {
        ss_block_fifo_destroy(writer.fifo)
        writer.scratch.deallocate()
    }

    var dropped: Int { Int(ss_block_fifo_dropped(writer.fifo)) }

    func pop(into buffer: UnsafeMutablePointer<Float>) -> (frames: Int, hostNs: Int64)? {
        var host: Int64 = 0
        let n = ss_block_fifo_pop(writer.fifo, &host, buffer, Int32(Self.maxFrames))
        return n < 0 ? nil : (Int(n), host)
    }

    /// The audio thread's side: no allocation, no locks, no Swift objects.
    struct Writer: @unchecked Sendable {
        fileprivate let fifo: OpaquePointer
        fileprivate let scratch: UnsafeMutablePointer<Float>
        fileprivate let channels: Int

        /// `order` says which of the device's channels feeds each of ours.
        func push(_ input: UnsafePointer<AudioBufferList>, at time: AudioTimeStamp, order: UnsafeBufferPointer<Int>) {
            guard let hostNs = time.hostNs else { return }
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = buffers.first, first.mNumberChannels > 0 else { return }
            let frames = min(Int(first.mDataByteSize) / (4 * Int(first.mNumberChannels)), maxFrames)
            for c in 0..<channels {
                // A device hands over its channels in one or more buffers, with one or more channels each.
                var (channel, data, stride) = (order[c], UnsafeMutablePointer<Float>?.none, 1)
                for buffer in buffers {
                    let count = Int(buffer.mNumberChannels)
                    if channel < count {
                        (data, stride) = (buffer.mData?.assumingMemoryBound(to: Float.self).advanced(by: channel), count)
                        break
                    }
                    channel -= count
                }
                for f in 0..<frames { scratch[f * channels + c] = data?[f * stride] ?? 0 }
            }
            ss_block_fifo_push(fifo, hostNs, scratch, Int32(frames))
        }
    }
}
