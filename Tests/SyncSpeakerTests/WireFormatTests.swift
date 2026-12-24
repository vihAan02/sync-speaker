import Foundation
import Testing
@testable import SyncSpeaker

@Suite struct WireFormatTests {
    @Test func audioChunkRoundTrip() throws {
        let header = AudioChunkHeader(sampleRate: 48_000, epoch: 7, frameIndex: 123_456_789, ptsNs: -42, nsPerFrame: 20833.3335)
        let samples: [Float] = [0, 0.5, -0.5, 1, -1, 2]
        let data = samples.withUnsafeBufferPointer { header.encode($0) }
        #expect(data.count == AudioChunkHeader.size + samples.count * 2)
        let (decoded, out) = try #require(AudioChunkHeader.decode(data))
        #expect(decoded == header)
        #expect(out.count == samples.count)
        #expect(abs(out[1] - 0.5) < 1e-4 && out[5] == 1) // clipped
    }

    @Test func clockPacketRoundTrip() {
        let packet = ClockPacket(kind: .pong, seq: 99, t1: 1, t2: -2, t3: Int64.max)
        #expect(ClockPacket.decode(packet.encoded()) == packet)
    }

    @Test func surroundChunkCarriesOnlyTheChannelsAsked() throws {
        let header = AudioChunkHeader(sampleRate: 48_000, channels: 8, epoch: 1, frameIndex: 0, ptsNs: 0, nsPerFrame: 20833)
        let samples = (0..<16).map { Float($0) / 16 } // two frames
        let data = samples.withUnsafeBufferPointer { header.encode($0, mask: 0b0010_0100) }
        #expect(data.count == AudioChunkHeader.size + 2 * 2 * 2)
        let (decoded, out) = try #require(AudioChunkHeader.decode(data))
        #expect(decoded == header && out.count == 16)
        for (index, value) in out.enumerated() {
            let expected = [2, 5].contains(index % 8) ? samples[index] : 0
            #expect(abs(value - expected) < 1e-4)
        }
        #expect(AudioChunkHeader.decode(data.dropLast()) == nil)
        let silent = samples.withUnsafeBufferPointer { header.encode($0, mask: 0) }
        #expect(try #require(AudioChunkHeader.decode(silent)).samples.isEmpty)
    }

    @Test func controlMessagesRoundTrip() throws {
        let plan = OutputPlan(output: "main", render: SpeakerRender(role: .sideLeft, lowHz: 200), volume: 0.5, trimSeconds: 0.01)
        for message in [ControlMessage.play([plan]), .chirp(ChirpCommand(output: "main", up: true, startClusterNs: 5))] {
            #expect(try JSONDecoder().decode(ControlMessage.self, from: JSONEncoder().encode(message)) == message)
        }
    }

    /// Followers from before version 2 still introduce themselves, so the leader can ask for an update.
    @Test func olderHelloIsUnderstood() throws {
        let json = #"{"hello":{"_0":{"nodeID":"x","name":"Old Mac","role":"follower","version":1}}}"#
        let message = try JSONDecoder().decode(ControlMessage.self, from: Data(json.utf8))
        #expect(message == .hello(NodeHello(nodeID: "x", name: "Old Mac", version: 1)))
    }

    /// The speaker page builds and reads these by hand (web/src/speaker.ts).
    @Test func browserMessageShape() throws {
        func decode(_ json: String) throws -> BrowserMessage { try JSONDecoder().decode(BrowserMessage.self, from: Data(json.utf8)) }
        #expect(try decode(#"{"ping":{"t1":12.5}}"#) == .ping(t1: 12.5))
        #expect(try decode(#"{"hello":{"_0":{"nodeID":"x","name":"TV","kind":"tv","version":2}}}"#)
            == .hello(NodeHello(nodeID: "x", name: "TV", kind: .tv)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(decoding: try encoder.encode(BrowserMessage.pong(t1: 1, t2: 2, t3: 3)), as: UTF8.self)
            == #"{"pong":{"t1":1,"t2":2,"t3":3}}"#)
    }

    @Test func linkFramePrefix() {
        let frame = LinkFrame.encode(.audio, payload: Data([1, 2, 3]))
        #expect(LinkFrame.length(fromPrefix: frame.prefix(4)) == 4)
        #expect(frame[4] == LinkFrame.FrameType.audio.rawValue)
    }

    @Test func phoneMessageShape() throws {
        let json = #"{"pose":{"_0":{"position":[1,0,2],"forward":[0,-1],"tracking":"normal"}}}"#
        let message = try JSONDecoder().decode(PhoneMessage.self, from: Data(json.utf8))
        #expect(message == .pose(ListenerPose(position: [1, 0, 2], forward: [0, -1], tracking: .normal)))
    }

    @Test func phoneSpatialModeRoundTrip() throws {
        let json = String(decoding: try JSONEncoder().encode(PhoneMessage.spatialMode(.off)), as: UTF8.self)
        #expect(json == #"{"spatialMode":{"_0":"off"}}"#)
        #expect(try JSONDecoder().decode(PhoneMessage.self, from: Data(json.utf8)) == .spatialMode(.off))
    }
}
