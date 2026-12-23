import SwiftUI

/// Turns this iPhone into one of the speakers. It joins the leader the same way another Mac does.
@MainActor
@Observable
final class PhoneSpeaker {
    /// Its name in the remote.
    var name = UserDefaults.standard.string(forKey: "speaker.name") ?? UIDevice.current.name {
        didSet { UserDefaults.standard.set(name, forKey: "speaker.name") }
    }
    private(set) var isOn = false
    private(set) var isPlaying = false
    private(set) var status = ""
    /// Its letter among the speakers, once the leader has given it one.
    private(set) var letter: SpeakerID?

    @ObservationIgnored private var stopPlaying: (() -> Void)?

    /// Joins the given leader, or the first one it finds.
    func start(leaderHost: String?) {
        guard !isOn else { return }
        let output = PhoneOutput()
        let hello = NodeHello(nodeID: Self.nodeID, name: name.isEmpty ? UIDevice.current.name : name, kind: .phone)
        let node = FollowerNode(hello: hello, outputs: output, leaderHost: leaderHost)
        node.start()
        let updates = Task { [weak self] in
            while !Task.isCancelled {
                self?.update(node, output)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        stopPlaying = {
            updates.cancel()
            node.stop()
        }
        isOn = true
    }

    func stop() {
        stopPlaying?()
        stopPlaying = nil
        (isOn, isPlaying, status, letter) = (false, false, "", nil)
    }

    private func update(_ node: FollowerNode, _ output: PhoneOutput) {
        let link = node.linkStatus
        letter = link.connected ? output.plan?.letter : nil
        isPlaying = link.connected && output.problem == nil && output.statuses.allSatisfy(\.playout.locked)
        status = if let problem = output.problem { "Paused: \(problem)" }
            else if !link.connected { link.text.prefix(1).uppercased() + link.text.dropFirst() }
            else if isPlaying, let role = output.plan?.render.role { "Playing: \(role.name)" }
            else { "Getting in step…" }
    }

    private static let nodeID: String = {
        if let saved = UserDefaults.standard.string(forKey: "speaker.id") { return saved }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "speaker.id")
        return id
    }()
}

struct SpeakerScreen: View {
    let connection: LeaderConnection
    @Bindable var speaker: PhoneSpeaker

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Group {
                if let letter = speaker.letter {
                    Text(letter.rawValue)
                        .font(.system(size: 80, weight: .bold))
                        .foregroundStyle(speaker.isPlaying ? Color.white : .secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(speaker.isPlaying ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                                    in: RoundedRectangle(cornerRadius: 36))
                } else {
                    Image(uiImage: UIImage(named: "icon") ?? UIImage()).resizable()
                }
            }
            .frame(width: 144, height: 144)
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(speaker.isOn ? speaker.name : "Use this iPhone as a speaker").font(.title2.weight(.semibold))
                Text(speaker.isOn ? speaker.status : "It plays in step with your Mac and the other speakers.")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            Spacer()

            if speaker.isOn {
                Text("Keeps playing with the screen locked. Choose what it plays on the Remote tab, under Speakers.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                TextField("Name", text: $speaker.name)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .accessibilityLabel("Speaker name")
            }
            Button {
                if speaker.isOn {
                    speaker.stop()
                } else {
                    speaker.start(leaderHost: connection.isConnected ? connection.current?.host : nil)
                }
            } label: {
                Text(speaker.isOn ? "Stop" : "Start").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(speaker.isOn ? .secondary : .accentColor)
        }
        .padding(24)
        .background(Color.page)
    }
}
