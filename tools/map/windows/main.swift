// The real window code on this Mac's own screen, kept behind the desktop picture so that nobody sees it.
import AppKit
func awake() -> Bool { let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["-g", "assertions"]; p.standardOutput = o; try! p.run(); let d = o.fileHandleForReading.readDataToEndOfFile(); return String(decoding: d, as: UTF8.self).split(separator: "\n").contains { $0.contains("pid \(getpid())(") && $0.contains("PreventUserIdleDisplaySleep") } }
nonisolated(unsafe) var bad = 0
func check(_ n: String, _ ok: Bool) { if !ok { bad += 1 }; print(ok ? "ok  " : "FAIL", n) }
MainActor.assumeIsolated {
  let a = ScreenTarget(speaker: SpeakerID(rawValue: "A")), b = ScreenTarget(speaker: SpeakerID(rawValue: "B")), tv = ScreenTarget(speaker: SpeakerID(rawValue: "C"), display: "LG TV")
  do { let early = MapScreens(); early.show([a]); check("no app around it: no window", early.windows.isEmpty) }
  let app = NSApplication.shared; app.setActivationPolicy(.prohibited); app.finishLaunching(); let m = MapScreens()
  @MainActor func window(_ t: ScreenTarget) -> NSWindow? { m.windows[t]?.window }
  @MainActor func click(_ t: ScreenTarget) { let w = window(t)!; w.sendEvent(NSEvent.mouseEvent(with: .leftMouseDown, location: .init(x: 5, y: 5), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
  @MainActor func key(_ t: ScreenTarget, _ c: UInt16) { let w = window(t)!; w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: c)!) }
  m.show([]); check("off: no window", m.windows.isEmpty)
  m.show([a]); RunLoop.main.run(until: .now + 0.4); let s = NSScreen.screens.first { CGDisplayIsBuiltin($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID) != 0 }!
  check("fills the built-in screen, menu bar included", window(a)?.frame == s.frame && window(a)!.isVisible); check("can take keys", window(a)!.canBecomeKey); check("keeps the display on", awake())
  let first = window(a); m.show([a]); check("asked again: same window", window(a) === first)
  m.show([a, tv]); check("a TV that isn't connected: nothing extra, and the Mac's stays", m.windows.count == 1 && window(a) === first)
  key(a, 0); check("other keys do nothing", window(a) != nil); key(a, 53); check("Esc closes", window(a) == nil && !first!.isVisible); m.show([a]); check("stays closed", window(a) == nil); check("display may sleep again", !awake())
  m.show([]); m.show([a]); check("opens again next time", window(a) != nil); click(a); check("click closes", window(a) == nil)
  m.show([b]); check("new letter opens", window(b) != nil); m.show([]); check("map mode off closes", m.windows.isEmpty && !awake()); print(bad == 0 ? "all good" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1) }
