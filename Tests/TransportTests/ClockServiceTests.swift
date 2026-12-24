import Foundation
import Network
import Testing
@testable import Transport

/// Runs the clock over loopback, on ports the app doesn't use.
@Suite(.serialized) struct ClockServiceTests {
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
        let client = ClockClient()
        client.start(host: "127.0.0.1", port: 47_912)
        for _ in 0..<50 where !client.isSynced { try await Task.sleep(for: .milliseconds(100)) }
        #expect(client.isSynced)
        // Same Mac, same clock.
        #expect(abs(client.stats.offsetNs) < 2_000_000, "offset \(client.stats.offsetNs) ns")

        client.stop()
        for _ in 0..<20 where client.isSynced { try await Task.sleep(for: .milliseconds(100)) }
        #expect(client.map == nil)
    }
}
