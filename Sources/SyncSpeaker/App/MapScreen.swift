import AppKit
import IOKit.pwr_mgt
import SwiftUI

/// Map mode: fills the screen with a target that tells the iPhone's camera which Mac this is and where it stands.
@MainActor
final class MapScreen {
    private var window: NSWindow?
    private var shown: SpeakerID?
    private var keepingAwake: NSObjectProtocol?

    /// Shows the target of a speaker, or nothing. Once closed by hand it stays closed until map mode starts again.
    func show(_ speaker: SpeakerID?) {
        // Scripted runs have no app around them to close the window with.
        guard speaker != shown, NSApp != nil else { return }
        close()
        shown = speaker
        guard let speaker, let screen = NSScreen.screens.first(where: \.isBuiltIn) ?? .main,
              let target = MapTarget(speaker: speaker, on: screen) else { return }

        let window = TargetWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentView = NSHostingView(rootView: target)
        window.onDismiss = { [weak self] in self?.close() }
        window.setFrame(screen.frame, display: true)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        NSCursor.setHiddenUntilMouseMoves(true)
        self.window = window

        // Wake the display if it is asleep, and keep it on.
        var assertion = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity("SyncSpeaker map mode" as CFString, kIOPMUserActiveLocal, &assertion)
        keepingAwake = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "SyncSpeaker map mode")
    }

    private func close() {
        window?.close()
        window = nil
        keepingAwake.map(ProcessInfo.processInfo.endActivity)
        keepingAwake = nil
    }
}

/// Closes with a click, even while another app is active, or the Escape key.
private final class TargetWindow: NSWindow {
    var onDismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || (event.type == .keyDown && event.keyCode == 53) { onDismiss?() } else { super.sendEvent(event) }
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
    }
    var isBuiltIn: Bool { CGDisplayIsBuiltin(displayID) != 0 }
}

struct MapTarget: View {
    private let marker: MapMarker
    private let code: CGImage
    /// Width of the code in points.
    private let side: Double

    init?(speaker: SpeakerID, on screen: NSScreen) {
        self.init(speaker: speaker, screen: screen.frame.size, pixelsPerPoint: screen.backingScaleFactor,
                  millimeters: CGDisplayScreenSize(screen.displayID))
    }

    /// `millimeters` is the size of the display itself.
    init?(speaker: SpeakerID, screen: CGSize, pixelsPerPoint: Double, millimeters: CGSize) {
        // As large as fits with the empty border that codes need, with every square a whole number of pixels.
        let square = (screen.height * pixelsPerPoint * 0.82 / Double(MapMarker.modules)).rounded(.down)
        side = square * Double(MapMarker.modules) / pixelsPerPoint
        marker = MapMarker(speaker: speaker, size: side * millimeters.width / screen.width / 1000)
        guard marker.size > 0, let code = marker.code(scale: Int(square)) else { return nil }
        self.code = code
    }

    var body: some View {
        HStack(spacing: 0) {
            edge {
                Text(marker.speaker.rawValue).font(.system(size: side * 0.16, weight: .bold, design: .rounded))
            }
            Image(decorative: code, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: side, height: side)
                .padding(.horizontal, side * 4 / Double(MapMarker.modules))
            edge {
                Text("Map mode\nClick to close").font(.system(size: side * 0.02, weight: .medium)).multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(Color(red: 0.07, green: 0.12, blue: 0.2))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.93, green: 0.96, blue: 0.99))
        .environment(\.colorScheme, .light)
        .ignoresSafeArea()
    }

    /// Tracking crosses above and below a label, like on a film set. They give ARKit's own tracking something to hold on to.
    private func edge(@ViewBuilder label: () -> some View) -> some View {
        VStack(spacing: 0) {
            cross
            Spacer()
            label()
            Spacer()
            cross
        }
        .padding(.vertical, side * 0.08)
        .frame(maxWidth: .infinity)
    }

    private var cross: some View {
        ZStack {
            Rectangle().frame(width: side * 0.13, height: side * 0.018)
            Rectangle().frame(width: side * 0.018, height: side * 0.13)
        }
        .foregroundStyle(Color(red: 0.16, green: 0.5, blue: 0.96))
    }
}
