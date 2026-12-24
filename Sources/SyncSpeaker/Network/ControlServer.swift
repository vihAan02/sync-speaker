import Foundation
import Hummingbird
import HummingbirdWebSocket
import Logging

/// Serves the web UI and the `/ws/ui` + `/ws/phone` WebSockets on the leader.
func runControlServer(webRoot: String, leader: LeaderNode) async throws {
    var logger = Logger(label: "syncspeaker.http")
    logger.logLevel = .warning

    let router = Router()
    router.add(middleware: FileMiddleware(webRoot, searchForIndexHtml: true, logger: logger))
    router.get("/api/state") { _, _ -> Response in
        let body = try JSONEncoder().encode(leader.uiState())
        return Response(status: .ok, headers: [.contentType: "application/json", .cacheControl: "no-store"],
                        body: .init(byteBuffer: ByteBuffer(bytes: body)))
    }

    let ws = Router(context: BasicWebSocketRequestContext.self)
    ws.ws("/ws/ui") { inbound, outbound, _ in
        // Push state at 5 Hz, skipping unchanged snapshots.
        try await serve(leader, inbound, outbound, every: .milliseconds(200), skipUnchanged: true) { (command: UICommand) in
            if let reply = await leader.handle(command: command) { try await outbound.write(json: ["reply": reply]) }
        }
    }
    ws.ws("/ws/phone") { inbound, outbound, _ in
        leader.setPhoneConnected(true)
        defer { leader.setPhoneConnected(false) }
        try await serve(leader, inbound, outbound, every: .milliseconds(500), skipUnchanged: false) { (message: PhoneMessage) in
            leader.handle(phone: message)
        }
    }

    let app = Application(
        router: router,
        server: .http1WebSocketUpgrade(webSocketRouter: ws),
        // "::" listens on IPv6 and IPv4 alike; iPhone Personal Hotspot is IPv6-only, so "0.0.0.0" is unreachable there.
        configuration: .init(address: .hostname("::", port: Int(SyncConstants.httpPort)), serverName: "SyncSpeaker"),
        logger: logger
    )
    try await app.run()
}

/// Pushes the leader's state to one client while handling the messages it sends.
private func serve<Message: Decodable & SendableMetatype>(
    _ leader: LeaderNode, _ inbound: WebSocketInboundStream, _ outbound: WebSocketOutboundWriter, every interval: Duration,
    skipUnchanged: Bool, onMessage: @escaping @Sendable (Message) async throws -> Void
) async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask {
            var last: UIState?
            while !Task.isCancelled {
                let state = leader.uiState()
                if !skipUnchanged || state != last { try await outbound.write(json: ["state": state]) }
                last = state
                try await Task.sleep(for: interval)
            }
        }
        group.addTask {
            for try await message in inbound.messages(maxSize: 1 << 16) {
                guard case .text(let text) = message,
                      let decoded = try? JSONDecoder().decode(Message.self, from: Data(text.utf8)) else { continue }
                try await onMessage(decoded)
            }
        }
        // Whichever side ends first (usually the client closing) tears down the other.
        try await group.next()
        group.cancelAll()
    }
}

private extension WebSocketOutboundWriter {
    func write(json value: some Encodable) async throws {
        try await write(.text(String(decoding: JSONEncoder().encode(value), as: UTF8.self)))
    }
}
