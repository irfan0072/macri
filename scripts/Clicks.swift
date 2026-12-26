import AVKit
import AppKit
import SwiftUI

final class TestApp: NSApplication {
  override var isActive: Bool { true }
}
/// Acts as the key window without taking focus from the person using this Mac.
final class KeyWindow: NSWindow {
  override var isKeyWindow: Bool { true }
  override var isMainWindow: Bool { true }
  override var canBecomeKey: Bool { true }
}
final class Host<V: View>: NSHostingView<V> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
/// Drives the real interface with mouse and key events inside this process.
@main struct Clicks {
  static var failures = 0
  static func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
    print(ok ? "PASS" : "FAIL", name, ok ? "" : detail())
    if !ok { failures += 1 }
  }
  @MainActor static func main() {
    setvbuf(stdout, nil, _IONBF, 0)
    let app = TestApp.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      do { try await run() } catch { check(false, "run", error.localizedDescription) }
      print(failures == 0 ? "PASS all clicks" : "FAIL \(failures)")
      exit(failures == 0 ? 0 : 1)
    }
    app.run()
  }
  @MainActor static func run() async throws {
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    UserDefaults.standard.register(defaults: ["tour.editor": true])
    let movie = CommandLine.arguments[2]
    let file = dir.appending(path: "clicks.macri")
    var p = Project(path: movie, clips: [Span(start: 0, end: 8)])
    p.name = "Clicks"
    p.padding = 0
    p.zooms = [Zoom(start: 5, end: 7, x: 0.5, y: 0.5)]
    p.layers = [Layer(path: movie, video: true, length: 8, x: 0.97, y: 0.97)]
    try Editor.write(p, to: file)
    let ed = Editor()
    let rec = Recorder()
    let size = CGSize(width: 1240, height: 820)
    let win = KeyWindow(
      contentRect: CGRect(origin: CGPoint(x: 60, y: 60), size: size), styleMask: [.titled],
      backing: .buffered, defer: false)
    win.isReleasedWhenClosed = false
    let library = Library(folders: [dir])
    let host = Host(
      rootView: Workspace(rec: rec, ed: ed, library: library).frame(
        width: size.width, height: size.height))
    win.contentView = host
    win.orderFrontRegardless()
    ed.load(file)
    func rest(_ ms: Int = 350) async { try? await Task.sleep(for: .milliseconds(ms)) }
    await rest(1500)
    print("App active:", NSApp.isActive)
    check(!(win.firstResponder is NSText), "opening a video does not select its name")
    var stamp = 1.0
    func mouse(_ type: NSEvent.EventType, _ p: CGPoint) {
      stamp += 0.02
      // Points use a top left origin inside the content view.
      let e = NSEvent.mouseEvent(
        with: type, location: CGPoint(x: p.x, y: size.height - p.y), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
        context: nil, eventNumber: Int(stamp * 100), clickCount: 1, pressure: 1)!
      NSApplication.shared.postEvent(e, atStart: false)
    }
    func drag(_ a: CGPoint, _ b: CGPoint) async {
      mouse(.leftMouseDown, a)
      await rest(30)
      for i in 1...8 {
        let k = Double(i) / 8
        mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k))
        await rest(16)
      }
      mouse(.leftMouseUp, b)
      await rest()
    }
    func click(_ p: CGPoint) async {
      mouse(.leftMouseDown, p)
      await rest(40)
      mouse(.leftMouseUp, p)
      await rest()
    }
    func key(_ code: UInt16, _ text: String) {
      for type in [NSEvent.EventType.keyDown, .keyUp] {
        app(
          NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: win.windowNumber, context: nil, characters: text,
            charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!)
      }
    }
    func app(_ e: NSEvent) { NSApplication.shared.sendEvent(e) }
    func area() -> CGRect {
      let v = find(host, AVPlayerViewBox.self)!
      let r = v.convert(v.bounds, to: nil)
      return CGRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height)
    }
    let v = area()
    check(abs(v.width / v.height - 16.0 / 9) < 0.02 && v.width > 500, "preview fits its space", "\(v)")
    func at(_ x: Double, _ y: Double) -> CGPoint {
      CGPoint(x: v.minX + x * v.width, y: v.minY + y * v.height)
    }

    // macOS spends the first click on focusing a window.
    await click(CGPoint(x: 640, y: 25))
    ed.seek(1)
    ed.panel = .draw
    ed.tool = .arrow
    await rest()
    await drag(at(0.2, 0.3), at(0.6, 0.7))
    let arrow = ed.project?.marks?.first
    check(
      arrow.map { abs($0.points[0].x - 0.2) < 0.01 && abs($0.points[1].y - 0.7) < 0.01 } == true,
      "drawing lands under the pointer", "\(String(describing: arrow))")
    check(ed.tool == nil && ed.selection == arrow.map { .mark($0.id) }, "finished shape is selected")
    await drag(at(0.4, 0.5), at(0.5, 0.5))
    check(
      ed.project?.marks?.first.map { abs($0.points[0].x - 0.3) < 0.012 } == true,
      "shape moves with the pointer", "\(ed.project?.marks?.first?.points ?? [])")
    await drag(at(0.7, 0.7), at(0.9, 0.2))
    check(
      ed.project?.marks?.first.map {
        abs($0.points[1].x - 0.9) < 0.012 && abs($0.points[0].x - 0.3) < 0.012
      } == true, "handle resizes one end", "\(ed.project?.marks?.first?.points ?? [])")
    ed.tool = .pen
    await rest()
    await drag(at(0.1, 0.9), at(0.4, 0.9))
    check(ed.project?.marks?.count == 2 && (ed.project?.marks?.last?.points.count ?? 0) > 5, "pen stroke")
    ed.tool = nil

    ed.selection = nil
    ed.panel = .camera
    ed.seek(0.2)
    await rest()
    let cam = ed.project!.layers![0].x
    await drag(at(0.88, 0.8), at(0.5, 0.4))
    check((ed.project?.layers?[0].x ?? 1) < cam - 0.3, "camera is dragged on the video")

    // Timeline geometry: 14 point margin, eight seconds over the remaining width.
    let scroll = find(host, NSScrollViewBox.self, where: { $0.frame.width > 1000 })!
    let r = scroll.convert(scroll.bounds, to: nil)
    let top = size.height - r.maxY
    let unit = (r.width - 28) / 8
    func line(_ t: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + 14 + t * unit, y: top + y) }
    await click(line(4, 46))
    check(ed.selection == .clip(0) && abs(ed.time - 4) < 0.08, "clicking a clip selects and seeks", "\(ed.time) \(String(describing: ed.selection))")
    await click(line(2, 10))
    check(abs(ed.time - 2) < 0.08, "ruler seeks", "\(ed.time)")
    await drag(line(6, 88), line(4, 88))
    let z = ed.project!.zooms![0]
    check(abs(z.start - 3) < 0.1 && abs(z.end - 5) < 0.1, "zoom bar moves", "\(z)")
    check(ed.panel == .zoom && ed.selection == .zoom(z.id), "zoom bar opens its panel")
    await drag(line(4.97, 88), line(6, 88))
    check(abs((ed.project!.zooms![0].end) - 6) < 0.12 && abs(ed.project!.zooms![0].start - 3) < 0.1, "zoom edge resizes", "\(ed.project!.zooms![0])")
    await click(line(4, 46))
    await drag(line(7.97, 46), line(7, 46))
    check(abs(ed.project!.clips[0].end - 7.03) < 0.12, "clip edge trims", "\(ed.project!.clips)")

    win.makeFirstResponder(nil)
    let t = ed.time
    key(124, "\u{F703}")
    await rest(100)
    check(abs(ed.time - t - 1 / 30.0) < 0.01, "arrow key steps one frame", "\(t) \(ed.time)")
    let n = ed.project!.marks!.count
    ed.selection = .mark(ed.project!.marks![0].id)
    key(51, "\u{7F}")
    await rest(100)
    check(ed.project!.marks!.count == n - 1, "delete key removes the selection")
    key(49, " ")
    await rest(600)
    let moved = ed.time
    check(ed.playing && moved > t + 0.2, "space plays", "\(ed.playing) \(moved)")
    key(49, " ")
    await rest(200)
    check(!ed.playing, "space pauses")

    // Typing a space or backspace in a text field must not play or delete.
    let field = find(host, NSTextField.self)!
    win.makeFirstResponder(field)
    ed.selection = .zoom(ed.project!.zooms![0].id)
    await rest(100)
    key(49, " ")
    key(51, "\u{7F}")
    await rest(200)
    check(!ed.playing && ed.project!.zooms!.count == 1, "typing never triggers shortcuts")
    win.makeFirstResponder(nil)

    ed.seek(6.9)
    ed.play()
    await rest(900)
    check(!ed.playing && abs(ed.time - ed.project!.duration) < 0.12, "playback stops at the end", "\(ed.time) \(ed.project!.duration)")
    ed.play()
    await rest(400)
    check(ed.playing && ed.time < 2, "play restarts from the beginning", "\(ed.time)")
    ed.close()
    await rest(400)
    check(ed.project == nil, "home returns")
    let extra = dir.appending(path: "extra.macri")
    try FileManager.default.copyItem(at: file, to: extra)
    await rest(900)
    check(library.items.count == 2, "library shows a new file by itself", "\(library.items.count)")
    let stale = library.items.first { $0.url.lastPathComponent == "extra.macri" }
    try FileManager.default.removeItem(at: extra)
    check(stale.map { !library.verify($0) } == true, "a deleted video cannot be opened")
    await library.reload()
    try FileManager.default.copyItem(at: file, to: extra)
    await rest(900)
    try FileManager.default.removeItem(at: extra)
    await rest(900)
    check(library.items.map(\.url.lastPathComponent) == ["clicks.macri"], "library drops a file deleted in Finder", "\(library.items.count)")

    // The floating widget and the setup assistant in their real windows.
    let model = Launcher(rec)
    var closed = 0
    model.closed = { closed += 1 }
    model.show()
    await rest()
    let panel = NSApp.windows.first { $0 is LauncherPanel }
    let inside = panel.map { p in NSScreen.screens.contains { $0.visibleFrame.insetBy(dx: -1, dy: -1).contains(p.frame) } }
    check(panel?.isVisible == true && inside == true, "widget opens on screen", "\(String(describing: panel?.frame))")
    model.toggle(.options)
    panel?.cancelOperation(nil)
    check(model.tray == nil && model.visible, "Escape closes the open options first")
    panel?.setFrameOrigin(CGPoint(x: 0, y: (panel?.screen?.frame.maxY ?? 900) - 120))
    await rest(900)
    check(
      panel.map { p in p.frame.maxY <= (p.screen?.visibleFrame.maxY ?? 0) + 1 } == true,
      "widget keeps room for its options", "\(String(describing: panel?.frame))")
    panel?.cancelOperation(nil)
    check(!model.visible && closed == 1 && panel?.isVisible == false, "Escape closes the widget")
    let setup = Setup()
    setup.show(.welcome)
    await rest()
    check(setup.visible, "setup assistant opens")
    setup.next()
    check(setup.step == .screen, "setup moves to screen recording")
    for w in NSApp.windows where w.title == "Set up Macri" { w.close() }
    check(!setup.visible, "setup can be closed")
    for k in ["setup.step", "target"] { UserDefaults.standard.removeObject(forKey: k) }
  }
  typealias AVPlayerViewBox = AVPlayerView
  typealias NSScrollViewBox = NSScrollView
  @MainActor static func find<T: NSView>(_ v: NSView, _ type: T.Type, where ok: (T) -> Bool = { _ in true }) -> T? {
    if let hit = v as? T, ok(hit) { return hit }
    for s in v.subviews { if let hit = find(s, type, where: ok) { return hit } }
    return nil
  }
}
