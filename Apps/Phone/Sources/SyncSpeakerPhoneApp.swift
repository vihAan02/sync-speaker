import SwiftUI
import WebKit

@main
struct SyncSpeakerPhoneApp: App {
    @State private var connection = LeaderConnection()
    @State private var tracker = RoomTracker()
    @State private var speaker = PhoneSpeaker()

    var body: some Scene {
        WindowGroup {
            TabView {
                RoomScreen(connection: connection, tracker: tracker, ownSpeaker: speaker.letter)
                    .tabItem { Label("Room", systemImage: "location.viewfinder") }
                SpeakerScreen(connection: connection, speaker: speaker)
                    .tabItem { Label("Speaker", systemImage: "hifispeaker") }
                RemoteScreen(connection: connection)
                    .tabItem { Label("Remote", systemImage: "slider.horizontal.3") }
            }
            .onAppear {
                tracker.onMessage = { [connection] message in connection.send(message) }
                connection.onConnected = { [connection, tracker] in tracker.leaderSync().forEach(connection.send) }
                connection.startBrowsing()
                tracker.start()
            }
        }
    }
}

// MARK: Remote (the leader's web UI)

struct RemoteScreen: View {
    let connection: LeaderConnection

    var body: some View {
        Group {
            if let url = connection.webURL {
                // Ends above the tab bar, so the bar never covers a control.
                WebView(url: url)
            } else {
                ContentUnavailableView("Not connected", systemImage: "slider.horizontal.3",
                                       description: Text("Connect to a leader Mac on the Room tab."))
            }
        }
        .background(Color.page)
    }
}

extension Color {
    /// The remote's page color, shared by every tab.
    static let page = Color(red: 0.957, green: 0.969, blue: 0.984)
}

struct WebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Tells the remote to put its sections at the top: this app already has a tab bar at the bottom.
        configuration.applicationNameForUserAgent = "Mobile/15E148 SyncSpeakerApp"
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        load(in: view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        if view.url?.host != url.host { load(in: view) }
    }

    /// Skips the cache, so the page always matches the leader's version.
    private func load(in view: WKWebView) {
        view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
    }
}
