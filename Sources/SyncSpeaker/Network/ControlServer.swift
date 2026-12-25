import CoreImage
import Foundation
import Hummingbird
import HummingbirdWebSocket
import Logging

/// Serves the web UI, the page that turns a browser into a speaker, and their WebSockets on the leader.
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

    // Short enough to type with a TV remote.
    router.get("/speaker") { _, _ in Response.redirect(to: "/speaker.html", type: .temporary) }
    router.get("/api/speaker-qr.png") { _, _ -> Response in
        guard let address = leader.uiState().addresses.first, let png = qrCode("\(address)/speaker") else { return Response(status: .notFound) }
        return Response(status: .ok, headers: [.contentType: "image/png", .cacheControl: "no-store"],
                        body: .init(byteBuffer: ByteBuffer(bytes: png)))
    }

    // The map mode target for a browser speaker, one pixel per square.
    router.get("/api/map/:speaker") { _, context -> Response in
        guard let speaker = SpeakerID.all.first(where: { $0.rawValue == context.parameters.get("speaker") }),
              let png = MapMarker(speaker: speaker, size: nil).code().flatMap({ pngData(CIImage(cgImage: $0)) }) else {
            return Response(status: .notFound)
        }
        return Response(status: .ok, headers: [.contentType: "image/png"], body: .init(byteBuffer: ByteBuffer(bytes: png)))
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

    ws.ws("/ws/speaker") { inbound, outbound, _ in
        try await serveSpeaker(leader, inbound, outbound)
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

/// Runs one browser as a speaker: it introduces itself, then gets audio and instructions while it keeps its clock in step.
private func serveSpeaker(_ leader: LeaderNode, _ inbound: WebSocketInboundStream, _ outbound: WebSocketOutboundWriter) async throws {
    let decoder = JSONDecoder()
    func decode(_ message: WebSocketMessage) -> BrowserMessage? {
        if case .text(let text) = message { try? decoder.decode(BrowserMessage.self, from: Data(text.utf8)) } else { nil }
    }
    var messages = inbound.messages(maxSize: 1 << 16).makeAsyncIterator()
    guard let first = try await messages.next(), case .hello(let hello)? = decode(first) else { return }
    let browser = BrowserHost(hello: hello)
    leader.add(browser)
    defer { leader.remove(browser) }

    try await withThrowingTaskGroup(of: Void.self) { group in
        defer { group.cancelAll() }
        group.addTask { for await plan in browser.plans { try await outbound.write(json: BrowserMessage.play(plan)) } }
        group.addTask { for await chirp in browser.chirps { try await outbound.write(json: BrowserMessage.chirp(chirp)) } }
        group.addTask { for await chunk in browser.audio { try await outbound.write(.binary(ByteBuffer(bytes: chunk))) } }
        while let message = try await messages.next() {
            let t2 = HostClock.nowNs()
            switch decode(message) {
            case .ping(let t1): try await outbound.write(json: BrowserMessage.pong(t1: t1, t2: t2, t3: HostClock.nowNs()))
            case .status(let clock, let playout): browser.update(clock: clock, playout: playout)
            default: break
            }
        }
    }
}

/// A QR code as PNG, with the quiet border phones need to scan it.
private func qrCode(_ text: String) -> Data? {
    guard let filter = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(text.utf8), "inputCorrectionLevel": "M"]),
          let code = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
    let image = code.composited(over: CIImage(color: .white).cropped(to: code.extent.insetBy(dx: -32, dy: -32)))
    return pngData(image)
}

private func pngData(_ image: CIImage) -> Data? {
    CIContext().pngRepresentation(of: image, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
}

private extension WebSocketOutboundWriter {
    func write(json value: some Encodable) async throws {
        try await write(.text(String(decoding: JSONEncoder().encode(value), as: UTF8.self)))
    }
}
