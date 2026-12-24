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
    /// Whether to show the code that another iPhone recognizes this one by.
    private(set) var mapMode = false
    /// Leaders nearby that the user can pick from.
    private(set) var leaderChoices: [LeaderIdentity] = []
    /// The leader it is looking for, while it can't find it.
    private(set) var missingLeader: LeaderIdentity?

    @ObservationIgnored private var stopPlaying: (() -> Void)?

    /// The only leader to join when it isn't given one.
    private static var savedLeader: LeaderIdentity? {
        get { UserDefaults.standard.data(forKey: "speaker.leader").flatMap { try? JSONDecoder().decode(LeaderIdentity.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "speaker.leader") }
    }

    /// Joins this leader, and only this one from now on; nil joins whichever is nearby.
    func follow(_ leader: LeaderIdentity?) {
        Self.savedLeader = leader
        stop()
        start(leaderHost: nil)
    }

    /// Joins the leader at the given address. Without one, joins the saved leader, or the one nearby.
    func start(leaderHost: String?) {
        guard !isOn else { return }
        let output = PhoneOutput()
        let hello = NodeHello(nodeID: Self.nodeID, name: name.isEmpty ? UIDevice.current.name : name, kind: .phone)
        let node = FollowerNode(hello: hello, outputs: output, leaderHost: leaderHost, savedLeader: Self.savedLeader) { leader in
            Task { @MainActor in Self.savedLeader = leader }
        }
        node.start()
        let updates = Task { [weak self] in
            while !Task.isCancelled {
                self?.update(node, output)
                self?.missingLeader = leaderHost == nil && !node.linkStatus.connected ? Self.savedLeader : nil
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
        (isOn, isPlaying, status, letter, mapMode) = (false, false, "", nil, false)
        (leaderChoices, missingLeader) = ([], nil)
    }

    private func update(_ node: FollowerNode, _ output: PhoneOutput) {
        let link = node.linkStatus
        letter = link.connected ? output.plan?.letter : nil
        mapMode = link.connected && output.plan?.mapMode == true
        isPlaying = link.connected && output.problem == nil && node.status.outputs.allSatisfy(\.playout.locked)
        leaderChoices = node.leaderChoices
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
                if speaker.mapMode, let code = speaker.letter.flatMap({ MapMarker(speaker: $0, size: nil).code() }) {
                    Image(decorative: code, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .padding(32)
                        .background(.white, in: RoundedRectangle(cornerRadius: 24))
                } else if let letter = speaker.letter {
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
            .frame(width: speaker.mapMode ? 300 : 144, height: speaker.mapMode ? 300 : 144)
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(speaker.isOn ? speaker.name : "Use this iPhone as a speaker").font(.title2.weight(.semibold))
                Text(speaker.mapMode ? "Map mode: speaker \(speaker.letter?.rawValue ?? "")" : speaker.isOn ? speaker.status : "It plays in step with your Mac and the other speakers.")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)

            ForEach(speaker.leaderChoices) { leader in
                Button("Follow \(leader.name)") { speaker.follow(leader) }
            }
            if let missing = speaker.missingLeader {
                Button("Forget \(missing.name)") { speaker.follow(nil) }.font(.footnote)
            }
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
