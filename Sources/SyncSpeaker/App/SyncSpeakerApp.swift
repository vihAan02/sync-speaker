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
        MenuBarExtra {
            MenuContent(runner: runner)
                .frame(width: 360)
                .preferredColorScheme(.light)
        } label: {
            Image(nsImage: Self.menuBarIcon).accessibilityLabel("SyncSpeaker")
        }
        .menuBarExtraStyle(.window)
    }

    /// The app icon in outline: two overlapping speakers with the listener between them. macOS colors it to suit the menu bar.
    static let menuBarIcon: NSImage = {
        let icon = NSImage(size: NSSize(width: 23, height: 16), flipped: false) { bounds in
            NSColor.black.set()
            for x in [-4.3, 4.3] {
                let ring = NSBezierPath(ovalIn: NSRect(x: bounds.midX + x - 6.3, y: bounds.midY - 6.3, width: 12.6, height: 12.6))
                ring.lineWidth = 1.5
                ring.stroke()
            }
            NSBezierPath(ovalIn: NSRect(x: bounds.midX - 1.2, y: bounds.midY - 1.2, width: 2.4, height: 2.4)).fill()
            return true
        }
        icon.isTemplate = true
        return icon
    }()
}

private struct MenuContent: View {
    let runner: NodeRunner
    @State private var lines: [String] = []
    @State private var leaderHost = ""
    @State private var leaderChoices: [LeaderIdentity] = []
    @State private var savedLeader: LeaderIdentity?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 32, height: 32)
                Text("SyncSpeaker").font(.headline)
            }

            Picker("Role", selection: Binding(get: { runner.role }, set: { select($0) })) {
                Text("Off").tag(NodeRole?.none)
                Text("Leader").tag(NodeRole?.some(.leader))
                Text("Follower").tag(NodeRole?.some(.follower))
            }
            .pickerStyle(.segmented)

            if runner.role != .leader {
                HStack {
                    TextField("Leader host (blank = Bonjour)", text: $leaderHost)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveLeaderHost)
                }
            }

            if runner.role == .follower {
                ForEach(leaderChoices) { leader in
                    Button("Follow \(leader.name)") { runner.follow(leader) }
                }
                if let savedLeader, leaderHost.isEmpty {
                    HStack {
                        Text("Follows only \(savedLeader.name)").font(.caption)
                        Button("Forget") { runner.follow(nil) }.controlSize(.small)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.self) { line in
                    Text(line).font(.system(.caption, design: .monospaced)).lineLimit(2)
                }
            }

            Divider()

            if runner.role == .leader {
                Button {
                    NSWorkspace.shared.open(URL(string: "http://localhost:\(SyncConstants.httpPort)")!)
                } label: {
                    Text("Open Web UI").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            }
            HStack {
                if runner.role == .leader {
                    Button("Calibrate Sync") { runner.calibrate() }
                    Button("Map Mode") { runner.toggleMapMode() }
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
                leaderChoices = runner.leaderChoices
                savedLeader = runner.settings.savedLeader
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func saveLeaderHost() {
        runner.follow(host: leaderHost.isEmpty ? nil : leaderHost)
    }

    private func select(_ role: NodeRole?) {
        runner.settings.role = role
        guard let role else { return runner.stop() }
        runner.settings.leaderHost = leaderHost.isEmpty ? nil : leaderHost
        try? runner.start(role: role)
    }
}
