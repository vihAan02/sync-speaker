import Foundation
import Network
import Synchronization
import Testing
@testable import SyncSpeaker

/// Links over loopback, on ports the app doesn't use.
@Suite struct LinkConnectionTests {
    private final class Events: Sendable {
        let isReady = Mutex(false), isClosed = Mutex(false), accepted = Mutex<NWConnection?>(nil)

        func note(_ event: LinkConnection.Event) {
            switch event {
            case .ready: isReady.withLock { $0 = true }
            case .closed: isClosed.withLock { $0 = true }
            case .control, .audio: break
            }
        }
    }

    private func connect(port: UInt16, _ events: Events) -> LinkConnection {
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: LinkConnection.tcpParameters())
        let link = LinkConnection(connection: connection, queue: DispatchQueue(label: "test.link")) { _, event in events.note(event) }
        link.start()
        return link
    }

    private func wait(seconds: Double, for flag: borrowing Mutex<Bool>) async throws -> Bool {
        for _ in 0..<Int(seconds * 20) {
            if flag.withLock({ $0 }) { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return flag.withLock { $0 }
    }

    /// The other end sends one heartbeat and then stays silent without closing, as when it went out of range.
    @Test func closesWhenTheOtherEndGoesSilent() async throws {
        let queue = DispatchQueue(label: "test.silent"), events = Events()
        let listener = try NWListener(using: LinkConnection.tcpParameters(), on: 47_913)
        listener.newConnectionHandler = { connection in
            events.accepted.withLock { $0 = connection }
            connection.start(queue: queue)
            connection.send(content: LinkFrame.encode(.heartbeat, payload: Data()), completion: .idempotent)
        }
        listener.stateUpdateHandler = { _ in }
        listener.start(queue: queue)
        defer { listener.cancel() }
        try await Task.sleep(for: .milliseconds(300))

        let link = connect(port: 47_913, events)
        #expect(try await wait(seconds: 3, for: events.isReady))
        #expect(try await !wait(seconds: 3, for: events.isClosed), "a short silence is normal")
        #expect(try await wait(seconds: 6, for: events.isClosed))
        link.cancel()
    }

    @Test func givesUpAtOnceWhenNobodyListens() async throws {
        let events = Events(), link = connect(port: 47_914, events)
        #expect(try await wait(seconds: 3, for: events.isClosed))
        #expect(events.isReady.withLock { !$0 })
        link.cancel()
    }
}
