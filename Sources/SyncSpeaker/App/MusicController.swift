import Foundation

/// Controls Music.app on this Mac via AppleScript. Needs the Automation permission for "Music".
///
/// NSAppleScript is not thread-safe, so every call is serialized on the main actor. Scripts are short (<50 ms).
@MainActor
final class MusicController {
    /// Client action → AppleScript command.
    private static let commands = [
        "playpause": "playpause", "play": "play", "pause": "pause", "next": "next track", "previous": "previous track",
    ]

    nonisolated init() {}

    func perform(_ action: String) throws {
        if let command = Self.commands[action] { try tell(command) }
    }

    func setVolume(_ volume: Int) throws {
        try tell("set sound volume to \(max(0, min(100, volume)))")
    }

    func playPlaylist(named name: String) throws {
        try tell("play user playlist \"\(escape(name))\"")
    }

    func playTrack(persistentID: String) throws {
        try tell("play (first track of library playlist 1 whose persistent ID is \"\(persistentID.filter(\.isHexDigit))\")")
    }

    func status() -> UIState.Music {
        let script = """
        if application "Music" is running then
            tell application "Music"
                set out to (player state as text)
                set out to out & linefeed & (sound volume as text)
                try
                    set t to current track
                    set out to out & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (album of t)
                    set out to out & linefeed & ((duration of t) as text) & linefeed & ((player position) as text)
                end try
                return out
            end tell
        else
            return "notrunning"
        end if
        """
        guard let text = try? run(script), text != "notrunning" else { return UIState.Music() }
        let lines = text.components(separatedBy: "\n")
        func line(_ i: Int) -> String? { i < lines.count && !lines[i].isEmpty ? lines[i] : nil }
        // AppleScript formats reals with the user's locale decimal separator.
        func number(_ i: Int) -> Double? { line(i).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) } }
        return UIState.Music(running: true, state: line(0) ?? "stopped", name: line(2), artist: line(3), album: line(4),
                             duration: number(5), position: number(6), volume: line(1).flatMap { Int($0) })
    }

    func playlists() throws -> [String] {
        try run("""
        tell application "Music"
            set out to ""
            repeat with p in (user playlists whose special kind is none)
                set out to out & (name of p) & linefeed
            end repeat
            return out
        end tell
        """).split(separator: "\n").map(String.init)
    }

    func searchLibrary(_ query: String) throws -> [LibraryTrack] {
        try run("""
        tell application "Music"
            set found to search library playlist 1 for "\(escape(query))"
            set out to ""
            set n to 0
            repeat with t in found
                set out to out & (persistent ID of t) & tab & (name of t) & tab & (artist of t) & tab & (album of t) & linefeed
                set n to n + 1
                if n ≥ 25 then exit repeat
            end repeat
            return out
        end tell
        """).split(separator: "\n").compactMap { row in
            let f = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return f.count >= 4 ? LibraryTrack(id: f[0], name: f[1], artist: f[2], album: f[3]) : nil
        }
    }

    private func tell(_ command: String) throws {
        _ = try run("tell application \"Music\" to \(command)")
    }

    private func run(_ source: String) throws -> String {
        guard let script = NSAppleScript(source: source) else { throw MusicError("Could not compile AppleScript") }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error { throw MusicError(error[NSAppleScript.errorMessage] as? String ?? "AppleScript error") }
        return result.stringValue ?? ""
    }

    private func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

private struct MusicError: Error, CustomStringConvertible {
    let description: String

    init(_ message: String) {
        description = message
    }
}
