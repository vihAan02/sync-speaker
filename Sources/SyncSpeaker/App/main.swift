import CoreAudio
import Foundation

// Usage:
//   SyncSpeaker                                       menu-bar app (role chosen in the menu)
//   SyncSpeaker --role leader [--source tap|tone|tone71|INPUT] [--web-root DIR] [--volume 0...1]
//   SyncSpeaker --role follower [--leader-host HOST | --any-leader]
//                                                     --any-leader forgets which leader this Mac follows
//   SyncSpeaker --capture-test SECONDS OUT.wav        record the system tap to a WAV (diagnostic)

/// The word `offset` places after `name` on the command line.
func option(_ name: String, _ offset: Int = 1) -> String? {
    let args = CommandLine.arguments
    guard let index = args.firstIndex(of: name), index + offset < args.count else { return nil }
    return args[index + offset]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(1)
}

if let seconds = option("--capture-test").flatMap(Double.init), let path = option("--capture-test", 2) {
    do {
        try captureTest(seconds: seconds, path: path)
    } catch {
        fail("capture test failed: \(error)")
    }
} else if let role = option("--role").flatMap(NodeRole.init(rawValue:)) {
    // Headless node for scripted runs and testing.
    setvbuf(stdout, nil, _IOLBF, 0)
    let source = option("--source").flatMap(LeaderSource.Kind.init(name:))
    if let name = option("--source"), source == nil {
        fail("no sound input called \(name); there is \(AudioObjectID.inputs().map(\.input.name))")
    }
    let settings = SettingsStore(volumeOverride: option("--volume").flatMap(Double.init))
    if CommandLine.arguments.contains("--any-leader") { settings.savedLeader = nil }
    let runner = NodeRunner(settings: settings)
    do {
        try runner.start(role: role, source: source, leaderHost: option("--leader-host"), webRoot: option("--web-root"))
    } catch {
        fail("failed to start: \(error)")
    }
    print("SyncSpeaker \(role.rawValue) running. Ctrl-C to stop.")
    if role == .leader { print("Web UI: http://\(HostNames.localHostName):\(SyncConstants.httpPort)") }
    Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
        MainActor.assumeIsolated { print(runner.statusLines().joined(separator: " | ")) }
    }
    RunLoop.main.run()
} else {
    SyncSpeakerApp.main()
}
