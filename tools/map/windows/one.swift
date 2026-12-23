
import AppKit
struct SpeakerID: Equatable { var rawValue: String }
func awake() -> Bool { let p = Process(), o = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["-g", "assertions"]; p.standardOutput = o; try! p.run(); let d = o.fileHandleForReading.readDataToEndOfFile(); return String(decoding: d, as: UTF8.self).split(separator: "\n").contains { $0.contains("pid \(getpid())(") && $0.contains("PreventUserIdleDisplaySleep") } }
func check(_ n: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", n) }
MainActor.assumeIsolated {
  let a = SpeakerID(rawValue: "A"), b = SpeakerID(rawValue: "B")
  do { let early = MapScreen(); early.show(a); check("no app: no window", early.window == nil) }
  let app = NSApplication.shared; app.setActivationPolicy(.prohibited); app.finishLaunching(); let m = MapScreen()
  @MainActor func click() { m.window?.sendEvent(NSEvent.mouseEvent(with: .leftMouseDown, location: .init(x: 5, y: 5), modifierFlags: [], timestamp: 0, windowNumber: m.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
  @MainActor func key(_ c: UInt16) { m.window?.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: m.window!.windowNumber, context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: c)!) }
  m.show(nil); check("off: no window", m.window == nil)
  m.show(a); RunLoop.main.run(until: .now + 0.4); let s = NSScreen.screens.first { CGDisplayIsBuiltin($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID) != 0 }!
  check("fills the built-in screen, menu bar included \(m.window?.frame ?? .zero)", m.window?.frame == s.frame && m.window!.isVisible); check("can take keys", m.window!.canBecomeKey); check("keeps the display on", awake())
  let rep = m.window!.contentView!.bitmapImageRepForCachingDisplay(in: m.window!.contentView!.bounds)!; m.window!.contentView!.cacheDisplay(in: m.window!.contentView!.bounds, to: rep); try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "window.png"))
  let first = m.window; m.show(a); check("same speaker: same window", m.window === first)
  key(0); check("other keys do nothing", m.window != nil); key(53); check("Esc closes", m.window == nil && !first!.isVisible); m.show(a); check("stays closed", m.window == nil); check("display may sleep again", !awake())
  m.show(nil); m.show(a); check("opens again next time", m.window != nil); click(); check("click closes", m.window == nil)
  m.show(b); check("new letter opens", m.window != nil); m.show(nil); check("map mode off closes", m.window == nil && !awake()) }
