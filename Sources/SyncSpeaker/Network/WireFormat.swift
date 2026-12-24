import Foundation

/// Leader↔follower TCP link: `[UInt32 BE length][UInt8 type][payload]`, where length counts type + payload.
enum LinkFrame {
    enum FrameType: UInt8 {
        case control = 1 // JSON ControlMessage
        case audio = 2   // AudioChunk
    }

    static let prefixSize = 4
    static let maxLength = 8 * 1024 * 1024

    static func encode(_ type: FrameType, payload: Data) -> Data {
        var data = Data(capacity: prefixSize + 1 + payload.count)
        withUnsafeBytes(of: UInt32(payload.count + 1).bigEndian) { data.append(contentsOf: $0) }
        data.append(type.rawValue)
        data.append(payload)
        return data
    }

    static func length(fromPrefix prefix: Data) -> Int? {
        guard prefix.count == prefixSize else { return nil }
        let length = prefix.withUnsafeBytes { Int(UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self))) }
        return (1...maxLength).contains(length) ? length : nil
    }
}

/// Fixed 40-byte little-endian header in front of every audio chunk, followed by interleaved stereo int16 samples.
struct AudioChunkHeader: Equatable {
    static let size = 40
    private static let magic: UInt32 = 0x5353_4155 // "SSAU"
    private static let layout: [UInt8] = [1, 2, 0, 0] // version, channels, int16, reserved

    var sampleRate: UInt32
    /// Changes whenever the leader restarts capture; receivers reset their timeline.
    var epoch: UInt32
    /// Absolute index of the first frame in this chunk.
    var frameIndex: Int64
    /// Cluster time at which `frameIndex` should leave the speakers.
    var ptsNs: Int64
    /// Cluster nanoseconds between frames, as measured at capture.
    var nsPerFrame: Double

    /// The encoded header followed by `samples`.
    func encode(_ samples: UnsafeBufferPointer<Float>) -> Data {
        var data = Data(capacity: Self.size + samples.count * 2)
        data.appendLE(Self.magic)
        data.append(contentsOf: Self.layout)
        data.appendLE(sampleRate)
        data.appendLE(epoch)
        data.appendLE(frameIndex)
        data.appendLE(ptsNs)
        data.appendLE(nsPerFrame.bitPattern)
        data.appendInt16LE(samples)
        return data
    }

    /// Returns nil for anything but a well-formed stereo int16 chunk.
    static func decode(_ data: Data) -> (header: AudioChunkHeader, samples: [Float])? {
        guard data.count >= size, (data.count - size) % 4 == 0 else { return nil }
        return data.withUnsafeBytes { raw in
            guard raw.loadLE(UInt32.self, at: 0) == magic, raw[5] == layout[1], raw[6] == layout[2] else { return nil }
            let header = AudioChunkHeader(
                sampleRate: raw.loadLE(UInt32.self, at: 8), epoch: raw.loadLE(UInt32.self, at: 12),
                frameIndex: raw.loadLE(Int64.self, at: 16), ptsNs: raw.loadLE(Int64.self, at: 24),
                nsPerFrame: Double(bitPattern: raw.loadLE(UInt64.self, at: 32)))
            return (header, stride(from: size, to: raw.count, by: 2).map { Float(raw.loadLE(Int16.self, at: $0)) / 32767 })
        }
    }
}

/// NTP-style exchange. The follower stamps t1 on send and t4 on receive; the leader stamps t2/t3.
struct ClockPacket: Equatable {
    private static let magic: UInt32 = 0x5353_434B // "SSCK"

    enum Kind: UInt32 { case ping = 1, pong = 2 }

    var kind: Kind
    var seq: UInt64
    var t1: Int64
    var t2: Int64 = 0
    var t3: Int64 = 0

    func encoded() -> Data {
        var data = Data(capacity: 40)
        data.appendLE(Self.magic)
        data.appendLE(kind.rawValue)
        data.appendLE(seq)
        data.appendLE(t1)
        data.appendLE(t2)
        data.appendLE(t3)
        return data
    }

    static func decode(_ data: Data) -> ClockPacket? {
        guard data.count >= 40 else { return nil }
        return data.withUnsafeBytes { raw in
            guard raw.loadLE(UInt32.self, at: 0) == magic, let kind = Kind(rawValue: raw.loadLE(UInt32.self, at: 4))
            else { return nil }
            return ClockPacket(kind: kind, seq: raw.loadLE(UInt64.self, at: 8), t1: raw.loadLE(Int64.self, at: 16),
                               t2: raw.loadLE(Int64.self, at: 24), t3: raw.loadLE(Int64.self, at: 32))
        }
    }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    /// Samples as int16, clipped to [-1, 1].
    mutating func appendInt16LE(_ samples: some Sequence<Float>) {
        for s in samples { appendLE(Int16(Swift.max(-1, Swift.min(1, s)) * 32767)) }
    }
}

private extension UnsafeRawBufferPointer {
    func loadLE<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T {
        T(littleEndian: loadUnaligned(fromByteOffset: offset, as: T.self))
    }
}
