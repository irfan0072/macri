import AVFoundation
import AppKit
import ScreenCaptureKit

@main struct Live {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      let uhd = CommandLine.arguments[1] == "4k"
      let win = NSWindow(
        contentRect: NSRect(x: 80, y: 100, width: uhd ? 1920 : 960, height: uhd ? 1080 : 540),
        styleMask: [.borderless],
        backing: .buffered, defer: false)
      win.title = "Macri capture benchmark"
      win.backgroundColor = .systemIndigo
      let label = NSTextField(labelWithString: "Macri")
      label.textColor = .white
      label.font = .monospacedSystemFont(ofSize: 44, weight: .bold)
      label.frame = NSRect(x: 60, y: 230, width: 820, height: 70)
      win.contentView?.addSubview(label)
      if uhd {
        win.level = .floating
        win.setFrameOrigin(NSPoint(x: 900, y: 600))
      }
      win.orderFrontRegardless()
      let start = CACurrentMediaTime()
      let timer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { _ in
        let t = CACurrentMediaTime() - start
        label.stringValue = String(format: "Macri   •   LIVE   %07.3f", t)
        label.frame.origin.y = 235 + 120 * sin(t * 2)
      }
      do {
        try await Task.sleep(for: .milliseconds(500))
        let content = try await SCShareableContent.currentProcess
        guard let w = content.windows.first(where: { $0.windowID == win.windowNumber }) else {
          throw Problem("Own window unavailable")
        }
        let r = Recorder()
        if uhd { r.cap = 3840 }
        r.windows = [w]
        r.source = "w\(w.windowID)"
        r.audio = false
        r.mic = false
        r.delay = 0
        r.pointer = false
        r.clicks = false
        let pause = ["pause", "sleep"].contains(CommandLine.arguments[1])
        r.fps = Int(CommandLine.arguments[1]) ?? 30
        r.directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        #if MACRI_QA
          let mode = CommandLine.arguments[1]
          if mode == "area" {
            guard let display = content.displays.first(where: { $0.frame.contains(w.frame) }) else {
              throw Problem("Cannot fit test window on screen.")
            }
            r.sources = [display]
            r.source = "d\(display.displayID)"
            r.areaTestWindow = w
            r.area = CGRect(x: w.frame.minX + 40, y: w.frame.minY + 40, width: 640, height: 360)
          }
          if mode == "moving" {
            r.pointer = true
            r.smooth = true
          }
          if mode == "faults" {
            r.mic = true
            r.refuseMic = true
            await r.record()
            precondition(!r.busy && r.error?.contains("microphone") == true)
            r.mic = false
            r.error = nil
            r.testSpace = 10
            await r.record()
            precondition(!r.busy && r.error?.contains("disk space") == true)
            r.error = nil
            r.testSpace = nil
            r.delay = 3
            let task = Task { await r.record() }
            try await Task.sleep(for: .milliseconds(200))
            await r.stop()
            await task.value
            precondition(!r.busy && r.error == nil)
            print("PASS simulated denied microphone, low disk and countdown cancellation")
            exit(0)
          }
        #endif
        if mode == "draw" {
          try await drawing(r, win)
          exit(0)
        }
        var result: URL?
        r.done = { file, _ in result = file }
        await r.record()
        for _ in 0..<50 where r.phase == "Starting" {
          try await Task.sleep(for: .milliseconds(100))
        }
        guard r.phase == "Recording" else { throw Problem(r.error ?? r.phase) }
        #if MACRI_QA
          if mode == "moving" {
            win.setFrameOrigin(NSPoint(x: 145, y: 120))
            try await Task.sleep(for: .milliseconds(450))
            guard abs(r.testBounds.minX - 145) < 2 else { throw Problem("Window tracking failed.") }
            print("PASS updated capture coordinates")
          }
        #endif
        if mode == "disconnect" {
          try await Task.sleep(for: .seconds(2))
          win.orderOut(nil)
          win.isReleasedWhenClosed = false
          win.close()
          for _ in 0..<60 where r.busy { try await Task.sleep(for: .milliseconds(100)) }
          print("Window closed", r.phase, r.error ?? "no error")
          guard !r.busy else { throw Problem("Window close did not finalize") }
        } else if pause {
          try await Task.sleep(for: .seconds(3))
          if mode == "sleep" { await r.prepareForSleep() } else { await r.stop(pause: true) }
          for _ in 0..<60 where r.phase != "Paused" {
            try await Task.sleep(for: .milliseconds(100))
          }
          guard r.phase == "Paused" else { throw Problem(r.error ?? r.phase) }
          let parts = try FileManager.default.contentsOfDirectory(
            at: r.directory, includingPropertiesForKeys: nil
          ).filter { $0.pathExtension == "macri" }
          precondition(parts.count == 1)
          let edit = try JSONDecoder().decode(Project.self, from: Data(contentsOf: parts[0]))
          precondition(edit.duration > 2 && edit.segmentStarts == [0])
          _ = try Render(edit)
          print("PASS paused segment recovery")
          try await Task.sleep(for: .seconds(2))
          await r.record()
          for _ in 0..<60 where r.phase == "Starting" {
            try await Task.sleep(for: .milliseconds(100))
          }
          guard r.phase == "Recording" else { throw Problem(r.error ?? r.phase) }
          try await Task.sleep(for: .seconds(3))
        } else {
          try await Task.sleep(
            for: .seconds(Int(ProcessInfo.processInfo.environment["MACRI_SECONDS"] ?? "6") ?? 6))
        }
        await r.stop()
        for _ in 0..<100 where r.busy { try await Task.sleep(for: .milliseconds(100)) }
        guard let result else { throw Problem(r.error ?? r.phase) }
        let saved = try JSONDecoder().decode(
          Project.self,
          from: Data(contentsOf: result.deletingPathExtension().appendingPathExtension("macri")))
        precondition(saved.segmentStarts?.count == (pause ? 2 : 1))
        _ = try Render(saved)
        print("PASS final project recovery")
        timer.invalidate()
        print("Captured", result.path)
        exit(0)
      } catch {
        print("Capture failed", error.localizedDescription)
        exit(1)
      }
    }
    app.run()
  }
  /// Sends real mouse events to the drawing layer during a capture.
  @MainActor static func drawing(_ r: Recorder, _ win: NSWindow) async throws {
    func wait(_ phase: String) async throws {
      for _ in 0..<80 where r.phase != phase { try await Task.sleep(for: .milliseconds(100)) }
      guard r.phase == phase else { throw Problem("Expected \(phase): \(r.error ?? r.phase)") }
    }
    r.showKeys = true
    let main = NSWindow(
      contentRect: CGRect(x: 1100, y: 100, width: 200, height: 120), styleMask: [.titled],
      backing: .buffered, defer: false)
    main.isReleasedWhenClosed = false
    main.orderFrontRegardless()
    let hud = Hud(r)
    func panels() -> Int { NSApp.windows.filter { $0 is FloatPanel && $0.isVisible }.count }
    var result: URL?
    r.done = { file, _ in result = file }
    await r.record()
    try await wait("Recording")
    try await Task.sleep(for: .milliseconds(200))
    guard panels() == 2, !main.isVisible else { throw Problem("Controls missing: \(panels())") }
    let canvas = NSApp.windows.first { $0.contentView is DrawingView }!
    precondition(canvas.ignoresMouseEvents, "the drawing layer must not block other apps")
    r.drawing = true
    try await Task.sleep(for: .milliseconds(100))
    precondition(!canvas.ignoresMouseEvents, "drawing mode must receive the mouse")
    let pen = Pen()
    let top = NSScreen.screens[0].frame.maxY
    let s = NSScreen.screens[0].frame
    let view = DrawingView(r, pen, CGRect(x: s.minX, y: top - s.maxY, width: s.width, height: s.height))
    let layer = NSWindow(contentRect: s, styleMask: .borderless, backing: .buffered, defer: false)
    layer.contentView = view
    let t = view.target
    func send(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
      let e = NSEvent.mouseEvent(
        with: type, location: CGPoint(x: t.minX + x * t.width, y: t.minY + (1 - y) * t.height),
        modifierFlags: [], timestamp: 0, windowNumber: layer.windowNumber, context: nil,
        eventNumber: 0, clickCount: 1, pressure: 1)!
      switch type {
      case .leftMouseDown: view.mouseDown(with: e)
      case .leftMouseDragged: view.mouseDragged(with: e)
      default: view.mouseUp(with: e)
      }
    }
    r.drawing = true
    send(.leftMouseDown, 0.2, 0.3)
    for i in 1...10 {
      send(.leftMouseDragged, 0.2 + Double(i) * 0.05, 0.3)
      try await Task.sleep(for: .milliseconds(20))
    }
    send(.leftMouseUp, 0.7, 0.3)
    pen.kind = .box
    send(.leftMouseDown, 0.1, 0.1)
    send(.leftMouseUp, 0.1, 0.1)
    precondition(r.marks.count == 1, "an accidental click must not leave a shape")
    send(.leftMouseDown, 0.1, 0.1)
    send(.leftMouseDragged, 0.5, 0.6)
    send(.leftMouseUp, 0.5, 0.6)
    r.press("⌘ S")
    pen.erasing = true
    send(.leftMouseDown, 0.3, 0.5)
    send(.leftMouseUp, 0.3, 0.5)
    guard r.marks.count == 2, r.marks[0].end > 1000, r.marks[1].end < 100 else {
      throw Problem("Eraser hit the wrong drawing")
    }
    await r.stop(pause: true)
    try await wait("Paused")
    precondition(r.now == nil && !r.drawing)
    await r.record()
    try await wait("Recording")
    try await Task.sleep(for: .milliseconds(700))
    r.clearMarks()
    try await Task.sleep(for: .milliseconds(700))
    await r.stop()
    try await wait("Ready")
    try await Task.sleep(for: .milliseconds(300))
    guard panels() == 0, main.isVisible else { throw Problem("Controls stayed open") }
    _ = hud
    print("PASS controls appear, pass clicks through, and restore the main window")
    guard let result else { throw Problem(r.error ?? "No file") }
    let p = try Editor.read(result.deletingPathExtension().appendingPathExtension("macri"))
    let m = p.marks ?? []
    guard m.count == 2, m[0].points.count == 11, m[0].end < p.duration - 0.3, m[0].end > 0.8,
      abs(m[0].points[0].x - 0.2) < 0.01, abs(m[0].points[10].y - 0.3) < 0.01,
      p.keys?.first?.text == "⌘ S"
    else { throw Problem("Saved drawings are wrong: \(m) \(p.duration)") }
    _ = try Render(p)
    let left = try FileManager.default.contentsOfDirectory(atPath: r.directory.path)
    precondition(left.filter { $0.hasSuffix(".macri") }.count == 1, "one project per recording")
    print("PASS drawings, eraser, pause and clear are saved in place")

    let old = Set(left)
    r.done = { _, _ in fatalError("A discarded take opened") }
    for paused in [false, true] {
      await r.record()
      try await wait("Recording")
      try await Task.sleep(for: .milliseconds(600))
      if paused {
        await r.stop(pause: true)
        try await wait("Paused")
      }
      await r.discard()
      try await wait("Ready")
    }
    let now = Set(try FileManager.default.contentsOfDirectory(atPath: r.directory.path))
    guard now == old else { throw Problem("Discard left \(now.subtracting(old))") }
    print("PASS discard removes only its own take")
  }
}
