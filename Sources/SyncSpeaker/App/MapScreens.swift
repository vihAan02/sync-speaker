import AppKit
import IOKit.pwr_mgt
import SwiftUI

/// Map mode: fills screens with targets that tell the iPhone's camera which speaker this is and where it stands. The Mac's
/// own target goes on its built-in screen, and that of a TV it plays on goes on the TV.
@MainActor
final class MapScreens {
    private var windows: [ScreenTarget: (window: NSWindow, display: CGDirectDisplayID)] = [:]
    /// Closed by hand. They stay closed until map mode starts again.
    private var dismissed: Set<ScreenTarget> = []
    private var keepingAwake: NSObjectProtocol?

    /// Shows exactly these targets. Called again and again, so that it keeps up with screens that come and go.
    func show(_ targets: Set<ScreenTarget>) {
        // Scripted runs have no app around them to close the windows with.
        guard NSApp != nil else { return }
        dismissed.formIntersection(targets)
        guard !targets.isEmpty || !windows.isEmpty else { return }
        let screens = NSScreen.screens
        let chosen = Self.choose(targets, among: screens.map(\.display)).mapValues { screens[$0] }
        for (target, shown) in windows where chosen[target]?.displayID != shown.display { close(target) }
        for (target, screen) in chosen where windows[target] == nil && !dismissed.contains(target) { open(target, on: screen) }
        keepAwake(!windows.isEmpty)
    }

    struct Display {
        var name: String
        var isBuiltIn = false
        /// Shows the same picture as another one, so a target would be in two places at once.
        var isMirrored = false
    }

    /// Which display each target belongs on, if there is one.
    nonisolated static func choose(_ targets: Set<ScreenTarget>, among displays: [Display]) -> [ScreenTarget: Int] {
        var free = displays.indices.filter { !displays[$0].isMirrored }
        var chosen: [ScreenTarget: Int] = [:]
        // TVs first, so that a Mac without a screen of its own takes one that is left over.
        for target in targets.sorted(by: { ($0.display == nil ? 1 : 0, $0.speaker) < ($1.display == nil ? 1 : 0, $1.speaker) }) {
            let external = free.filter { !displays[$0].isBuiltIn }
            let matches = target.display == nil ? free.filter { displays[$0].isBuiltIn } + external
                : external.filter { displays[$0].name == target.display }
            // Two TVs with the same name can't be told apart. A name that isn't there can only mean the one TV there is.
            let index = target.display == nil ? matches.first : matches.count == 1 ? matches[0] : external.count == 1 ? external[0] : nil
            guard let index else { continue }
            chosen[target] = index
            free.removeAll { $0 == index }
        }
        return chosen
    }

    private func open(_ target: ScreenTarget, on screen: NSScreen) {
        guard let view = MapTarget(speaker: target.speaker, on: screen) else { return }
        let window = TargetWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.contentView = NSHostingView(rootView: view)
        window.onDismiss = { [weak self] in
            self?.dismissed.insert(target)
            self?.close(target)
        }
        window.setFrame(screen.frame, display: true)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        NSCursor.setHiddenUntilMouseMoves(true)
        windows[target] = (window, screen.displayID)
    }

    private func close(_ target: ScreenTarget) {
        windows.removeValue(forKey: target)?.window.close()
    }

    /// Wakes the displays if they are asleep, and keeps them on.
    private func keepAwake(_ on: Bool) {
        guard on != (keepingAwake != nil) else { return }
        if on {
            var assertion = IOPMAssertionID(0)
            IOPMAssertionDeclareUserActivity("SyncSpeaker map mode" as CFString, kIOPMUserActiveLocal, &assertion)
            keepingAwake = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "SyncSpeaker map mode")
        } else {
            keepingAwake.map(ProcessInfo.processInfo.endActivity)
            keepingAwake = nil
        }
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
    var display: MapScreens.Display {
        MapScreens.Display(name: localizedName, isBuiltIn: CGDisplayIsBuiltin(displayID) != 0, isMirrored: CGDisplayIsInMirrorSet(displayID) != 0)
    }
}

struct MapTarget: View {
    private let marker: MapMarker
    private let code: CGImage
    /// Width of the code in points.
    private let side: Double

    init?(speaker: SpeakerID, on screen: NSScreen) {
        // TVs and projectors often report a made-up size.
        self.init(speaker: speaker, screen: screen.frame.size, pixelsPerPoint: screen.backingScaleFactor,
                  millimeters: screen.display.isBuiltIn ? CGDisplayScreenSize(screen.displayID) : nil)
    }

    /// `millimeters` is the size of the display itself, if known.
    init?(speaker: SpeakerID, screen: CGSize, pixelsPerPoint: Double, millimeters: CGSize?) {
        // As large as fits with the empty border that codes need, with every square a whole number of pixels.
        let square = (screen.height * pixelsPerPoint * 0.82 / Double(MapMarker.modules)).rounded(.down)
        side = square * Double(MapMarker.modules) / pixelsPerPoint
        let width = side / screen.width * (millimeters?.width ?? 0) / 1000
        marker = MapMarker(speaker: speaker, size: width > 0 ? width : nil)
        guard let code = marker.code(scale: Int(square)) else { return nil }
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
