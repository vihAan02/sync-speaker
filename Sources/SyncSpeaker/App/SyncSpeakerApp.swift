import AppKit
import AVFoundation
import SwiftUI

struct SyncSpeakerApp: App {
    @State private var runner: NodeRunner

    /// Resume the saved role at launch, not when the menu is first opened, so the web UI is served right away.
    init() {
        let runner = NodeRunner(settings: SettingsStore())
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        if let role = runner.settings.role { try? runner.start(role: role) }
        _runner = State(initialValue: runner)
    }

    var body: some Scene {
        MenuBarExtra("SyncSpeaker", systemImage: "hifispeaker.2.fill") {
            MenuContent(runner: runner)
                .frame(width: 360)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuContent: View {
    let runner: NodeRunner
    @State private var lines: [String] = []
    @State private var leaderHost = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SyncSpeaker").font(.headline)

            Picker("Role", selection: Binding(get: { runner.role }, set: { select($0) })) {
                Text("Off").tag(NodeRole?.none)
                Text("Leader (A)").tag(NodeRole?.some(.leader))
                Text("Follower (B)").tag(NodeRole?.some(.follower))
            }
            .pickerStyle(.segmented)

            if runner.role != .leader {
                HStack {
                    TextField("Leader host (blank = Bonjour)", text: $leaderHost)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveLeaderHost)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.self) { line in
                    Text(line).font(.system(.caption, design: .monospaced)).lineLimit(2)
                }
            }

            Divider()

            HStack {
                if runner.role == .leader {
                    Button("Open Web UI") {
                        NSWorkspace.shared.open(URL(string: "http://localhost:\(SyncConstants.httpPort)")!)
                    }
                    Button("Calibrate Sync") { runner.calibrate() }
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .onAppear { leaderHost = runner.settings.leaderHost ?? "" }
        .task {
            while !Task.isCancelled {
                lines = runner.statusLines()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func saveLeaderHost() {
        runner.settings.leaderHost = leaderHost.isEmpty ? nil : leaderHost
    }

    private func select(_ role: NodeRole?) {
        runner.settings.role = role
        guard let role else { return runner.stop() }
        saveLeaderHost()
        try? runner.start(role: role)
    }
}
