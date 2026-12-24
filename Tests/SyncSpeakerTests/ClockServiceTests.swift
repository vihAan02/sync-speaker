import Foundation
import Synchronization
import Testing
@testable import SyncSpeaker

/// Runs the clock over loopback, on ports the app doesn't use.
@Suite(.serialized) struct ClockServiceTests {
    private final class Clock: Sendable {
        let state = Mutex((map: ClockMap?.none, stats: ClockStats()))
    }

    @Test func takenPortIsAnError() throws {
        let first = ClockServer()
        try first.start(port: 47_911)
        defer { first.stop() }
        #expect(throws: PortInUseError.self) { try ClockServer().start(port: 47_911) }
    }

    @Test func followerSyncsAndForgetsTheClockWhenStopped() async throws {
        let server = ClockServer()
        try server.start(port: 47_912)
        defer { server.stop() }
        let client = ClockClient(), clock = Clock()
        client.onUpdate = { map, stats in clock.state.withLock { $0 = (map, stats) } }
        client.start(LinkClient.LeaderPath(host: "127.0.0.1"), port: 47_912)
        for _ in 0..<50 where clock.state.withLock({ $0.map == nil }) { try await Task.sleep(for: .milliseconds(100)) }
        // Same Mac, same clock.
        let (map, stats) = clock.state.withLock { $0 }
        #expect(map != nil)
        #expect(abs(stats.offsetMs) < 2, "offset \(stats.offsetMs) ms")

        client.stop()
        for _ in 0..<20 where clock.state.withLock({ $0.map != nil }) { try await Task.sleep(for: .milliseconds(100)) }
        #expect(clock.state.withLock { $0.map } == nil)
    }
}
