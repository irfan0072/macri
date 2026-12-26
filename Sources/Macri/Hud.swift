import AVFoundation
import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: Global shortcuts

/// Registers system-wide shortcuts. Carbon hot keys need no accessibility permission.
@MainActor final class Hotkeys {
  static let shared = Hotkeys()
  enum Action: UInt32, CaseIterable {
    case record = 1, pause, draw, clear
    var key: Int {
      switch self {
      case .record: kVK_ANSI_R
      case .pause: kVK_ANSI_P
      case .draw: kVK_ANSI_D
      case .clear: kVK_ANSI_X
      }
    }
    var label: String {
      switch self {
      case .record: "⌃⌥R"
      case .pause: "⌃⌥P"
      case .draw: "⌃⌥D"
      case .clear: "⌃⌥X"
      }
    }
  }
  var handler: ((Action) -> Void)?
  private var refs = [Action: EventHotKeyRef]()
  private var installed = false
  func set(_ action: Action, _ on: Bool) {
    if !installed {
      installed = true
      var type = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      InstallEventHandler(
        GetApplicationEventTarget(),
        { _, event, _ in
          var id = EventHotKeyID()
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &id)
          let raw = id.id
          DispatchQueue.main.async {
            if let action = Action(rawValue: raw) { Hotkeys.shared.handler?(action) }
          }
          return noErr
        }, 1, &type, nil, nil)
    }
    if on, refs[action] == nil {
      var ref: EventHotKeyRef?
      RegisterEventHotKey(
        UInt32(action.key), UInt32(controlKey | optionKey),
        EventHotKeyID(signature: 0x4d43_5255, id: action.rawValue), GetApplicationEventTarget(), 0,
        &ref)
      refs[action] = ref
    } else if !on, let ref = refs.removeValue(forKey: action) {
      UnregisterEventHotKey(ref)
    }
  }
}

// MARK: Shortcut display

func chord(_ flags: NSEvent.ModifierFlags, code: Int, characters: String?) -> String? {
  // Only shortcuts are kept. Ordinary typing, including passwords, is never read into the project.
  guard flags.contains(.command) || flags.contains(.control) else { return nil }
  // Macri's own shortcuts control the recording and do not belong in the video.
  if flags.intersection([.command, .control, .option, .shift]) == [.control, .option],
    Hotkeys.Action.allCases.contains(where: { $0.key == code })
  {
    return nil
  }
  let names: [Int: String] = [
    kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_Escape: "esc",
    kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
    kVK_ForwardDelete: "⌦", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
  ]
  let fallback = characters?.uppercased().trimmingCharacters(in: .controlCharacters) ?? ""
  let key = names[code] ?? fallback
  guard !key.isEmpty else { return nil }
  var out = [String]()
  if flags.contains(.control) { out.append("⌃") }
  if flags.contains(.option) { out.append("⌥") }
  if flags.contains(.shift) { out.append("⇧") }
  if flags.contains(.command) { out.append("⌘") }
  return (out + [key]).joined(separator: " ")
}
final class KeyWatcher {
  private var tap: CFMachPort?
  private var source: CFRunLoopSource?
  private let handler: (String) -> Void
  init(_ handler: @escaping (String) -> Void) { self.handler = handler }
  static var allowed: Bool { CGPreflightListenEventAccess() }
  func start() -> Bool {
    guard tap == nil else { return true }
    let me = Unmanaged.passUnretained(self).toOpaque()
    guard
      let port = CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
        eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
        callback: { _, type, event, info in
          let watcher = Unmanaged<KeyWatcher>.fromOpaque(info!).takeUnretainedValue()
          if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = watcher.tap { CGEvent.tapEnable(tap: tap, enable: true) }
          } else if event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
            let e = NSEvent(cgEvent: event),
            let text = chord(
              e.modifierFlags, code: Int(e.keyCode), characters: e.charactersIgnoringModifiers)
          {
            watcher.handler(text)
          }
          return Unmanaged.passUnretained(event)
        }, userInfo: me)
    else { return false }
    tap = port
    source = CFMachPortCreateRunLoopSource(nil, port, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
    return true
  }
  func stop() {
    if let tap { CFMachPortInvalidate(tap) }
    if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    tap = nil
    source = nil
  }
  deinit { stop() }
}

// MARK: Drawing on screen

@MainActor final class Pen: ObservableObject {
  @Published var kind = Mark.Kind.pen
  @Published var color = 0xff3b30
  @Published var width = 0.007
  /// Drawings disappear on their own after a few seconds.
  @Published var fades = false
  @Published var erasing = false
}
final class DrawingView: NSView {
  let rec: Recorder
  let pen: Pen
  let screenFrame: CGRect
  private var current: Mark?
  private var timer: Timer?
  init(_ rec: Recorder, _ pen: Pen, _ screenFrame: CGRect) {
    self.rec = rec
    self.pen = pen
    self.screenFrame = screenFrame
    super.init(frame: CGRect(origin: .zero, size: screenFrame.size))
    timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
      guard let self, !self.rec.marks.isEmpty else { return }
      self.needsDisplay = true
    }
  }
  required init?(coder: NSCoder) { nil }
  func close() { timer?.invalidate() }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
  /// Recorded area in this view's bottom-left coordinates.
  var target: CGRect {
    let f = rec.bounds
    return CGRect(
      x: f.minX - screenFrame.minX, y: screenFrame.maxY - f.maxY, width: f.width, height: f.height)
  }
  private func point(_ e: NSEvent, _ start: Double, _ now: Double) -> Focus {
    let p = convert(e.locationInWindow, from: nil)
    let t = target
    return Focus(
      t: max(0, now - start), x: min(1, max(0, (p.x - t.minX) / max(1, t.width))),
      y: min(1, max(0, 1 - (p.y - t.minY) / max(1, t.height))))
  }
  override func mouseDown(with event: NSEvent) {
    guard let now = rec.now else { return }
    let p = point(event, now, now)
    if pen.erasing {
      erase(p, now)
      return
    }
    var m = Mark(
      kind: pen.kind, points: pen.kind.isFreehand || pen.kind.isPoint ? [p] : [p, p], start: now,
      end: 864000, color: pen.color, width: pen.width)
    if pen.kind == .step {
      m.text = "\(rec.marks.filter { $0.kind == .step && $0.end > now }.count + 1)"
    }
    current = m
    rec.add(m)
    needsDisplay = true
  }
  override func mouseDragged(with event: NSEvent) {
    guard let now = rec.now else { return }
    if pen.erasing {
      erase(point(event, now, now), now)
      return
    }
    guard var m = current else { return }
    let p = point(event, m.start, now)
    if m.kind.isFreehand {
      if let last = m.points.last, hypot(last.x - p.x, last.y - p.y) < 0.0012 { return }
      m.points.append(p)
    } else if m.kind.isPoint {
      m.points[0] = p
    } else {
      m.points[1] = p
    }
    current = m
    rec.update(m)
    needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) {
    guard var m = current, let now = rec.now else { return }
    current = nil
    if !m.kind.isFreehand && !m.kind.isPoint && hypot(m.rect.width, m.rect.height) < 0.008 {
      rec.remove(m.id)
    } else if pen.fades {
      m.end = now + 3
      rec.update(m)
    }
    needsDisplay = true
  }
  private func erase(_ p: Focus, _ now: Double) {
    let hit = rec.marks.last { m in
      guard m.end > now else { return false }
      if m.kind.isFreehand { return m.points.contains { hypot($0.x - p.x, $0.y - p.y) < 0.025 } }
      return m.rect.insetBy(dx: -0.025, dy: -0.025).contains(CGPoint(x: p.x, y: p.y))
    }
    if let hit { rec.erase(hit.id) }
    needsDisplay = true
  }
  override func draw(_ dirty: NSRect) {
    guard let c = NSGraphicsContext.current?.cgContext else { return }
    let t = target
    if !rec.drawing {
    } else {
      // A barely visible fill keeps the transparent window clickable.
      c.setFillColor(gray: 0, alpha: 0.004)
      c.fill(bounds)
      c.setStrokeColor(NSColor(accent).withAlphaComponent(0.8).cgColor)
      c.setLineWidth(3)
      c.stroke(t.insetBy(dx: 1.5, dy: 1.5))
    }
    guard let now = rec.now else { return }
    c.clip(to: t)
    c.translateBy(x: t.minX, y: t.minY)
    for m in rec.marks where m.end > now { paint(m, c, t.size) }
  }
}

// MARK: Floating windows

class FloatPanel: NSPanel {
  init(_ frame: CGRect, level: NSWindow.Level) {
    super.init(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    self.level = level
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    sharingType = .none
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
  }
  override var canBecomeKey: Bool { false }
}
struct CameraPreview: NSViewRepresentable {
  let preview: AVCaptureVideoPreviewLayer
  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    view.layer = preview
    view.wantsLayer = true
    return view
  }
  func updateNSView(_ view: NSView, context: Context) {}
}
struct Countdown: View {
  @ObservedObject var rec: Recorder
  var body: some View {
    let n = rec.phase.split(separator: " ").last.map(String.init) ?? ""
    if rec.phase.hasPrefix("Starting in") {
      Text(n).font(.system(size: 120, weight: .bold, design: .rounded)).monospacedDigit()
        .foregroundStyle(.white).frame(width: 220, height: 220)
        .glass(110, floating: true).contentTransition(.numericText())
        .animation(.snappy, value: n)
    }
  }
}
/// Shows whole seconds so the menu bar and controls redraw once a second.
struct ClockText: View {
  @ObservedObject var meter: Meter
  var body: some View { Text(shortTime(Double(meter.seconds))).monospacedDigit() }
}
struct LevelBar: View {
  @ObservedObject var meter: Meter
  var body: some View {
    let level = meter.level
    let db = level > 0.0001 ? 20 * log10(Double(level)) : -80
    let v = min(1, max(0, (db + 50) / 50))
    Capsule().fill(.white.opacity(0.15)).frame(width: 5, height: 20).overlay(alignment: .bottom) {
      Capsule().fill(v > 0.94 ? .red : .green).frame(width: 5, height: max(3, 20 * v))
    }.accessibilityLabel("Microphone level")
  }
}
struct ControlBar: View {
  @ObservedObject var rec: Recorder
  @ObservedObject var pen: Pen
  @State private var asking = false
  @AppStorage("tour.bar") private var known = false
  private let tools: [Mark.Kind] = [
    .pen, .highlighter, .arrow, .line, .box, .ellipse, .step, .spotlight, .blur,
  ]
  var body: some View {
    VStack(spacing: 8) {
      if let error = rec.error {
        HStack(spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
          Text(error).font(.system(size: 13)).lineLimit(2).frame(maxWidth: 520)
          Button {
            rec.error = nil
          } label: {
            Image(systemName: "xmark")
          }.buttonStyle(IconStyle(size: 22)).accessibilityLabel("Dismiss")
        }.padding(10).glass(18, floating: true)
      }
      if !known && rec.phase == "Recording" && !rec.drawing {
        HStack(spacing: 10) {
          Image(systemName: "hand.point.down.fill").foregroundStyle(accent)
          Text("You are recording. Press the red button or \(Hotkeys.Action.record.label) to finish.")
            .font(.system(size: 13, weight: .medium))
          Button("Got it") { known = true }.buttonStyle(PillStyle())
        }.padding(8).padding(.leading, 8).glass(19, floating: true)
      }
      if rec.drawing && rec.phase == "Recording" {
        HStack(spacing: 4) {
          ForEach(tools, id: \.self) { kind in
            Button {
              pen.kind = kind
              pen.erasing = false
            } label: {
              Image(systemName: kind.symbol)
            }.buttonStyle(IconStyle(active: pen.kind == kind && !pen.erasing)).help(kind.label)
              .accessibilityLabel(kind.label)
          }
          Button {
            pen.erasing = true
          } label: {
            Image(systemName: "eraser")
          }.buttonStyle(IconStyle(active: pen.erasing)).help("Eraser").accessibilityLabel("Eraser")
          Divider().frame(height: 20)
          Swatches(value: $pen.color, size: 15)
          Divider().frame(height: 20)
          ForEach([0.004, 0.007, 0.013], id: \.self) { w in
            Button {
              pen.width = w
            } label: {
              Circle().frame(width: 4 + w * 700, height: 4 + w * 700)
            }.buttonStyle(IconStyle(active: pen.width == w, size: 26))
              .accessibilityLabel("Line width \(Int(w * 1000))")
          }
          Divider().frame(height: 20)
          Button {
            pen.fades.toggle()
          } label: {
            Image(systemName: "timer")
          }.buttonStyle(IconStyle(active: pen.fades)).help("Drawings disappear after 3 seconds")
            .accessibilityLabel("Disappearing ink")
          Button(action: rec.undoMark) { Image(systemName: "arrow.uturn.backward") }
            .buttonStyle(IconStyle()).help("Undo last drawing").accessibilityLabel("Undo drawing")
          Button(action: rec.clearMarks) { Image(systemName: "trash") }.buttonStyle(IconStyle())
            .help("Clear drawings  \(Hotkeys.Action.clear.label)").accessibilityLabel(
              "Clear drawings")
        }.padding(8).glass(20, floating: true)
      }
      HStack(spacing: 6) {
        if asking {
          Text("Move this recording to the Trash?").font(.system(size: 13)).padding(.leading, 8)
          Button("Keep") { asking = false }.buttonStyle(PillStyle())
          Button("Discard") { Task { await rec.discard() } }.buttonStyle(PillStyle(fill: .red))
        } else {
          Button {
            Task { await rec.stop() }
          } label: {
            RoundedRectangle(cornerRadius: 4).fill(.white).frame(width: 12, height: 12)
              .frame(width: 34, height: 34).background(.red, in: Circle())
          }.buttonStyle(.plain).disabled(!stoppable)
            .help("Stop  \(Hotkeys.Action.record.label)").accessibilityLabel("Stop recording")
          Group {
            if rec.phase == "Recording" { ClockText(meter: rec.meter) } else { Text(label) }
          }.font(.system(size: 15, weight: .semibold)).monospacedDigit()
            .frame(minWidth: 74, alignment: .leading).padding(.leading, 4)
          if rec.mic && rec.phase == "Recording" { LevelBar(meter: rec.meter) }
          if rec.phase == "Paused" {
            Button {
              Task { await rec.record() }
            } label: {
              Image(systemName: "play.fill")
            }.buttonStyle(IconStyle(active: true, size: 34)).help(
              "Resume  \(Hotkeys.Action.pause.label)"
            ).accessibilityLabel("Resume")
          } else {
            Button {
              Task { await rec.stop(pause: true) }
            } label: {
              Image(systemName: "pause.fill")
            }.buttonStyle(IconStyle(size: 34)).disabled(rec.phase != "Recording").help(
              "Pause  \(Hotkeys.Action.pause.label)"
            ).accessibilityLabel("Pause")
          }
          Button {
            rec.drawing.toggle()
          } label: {
            Image(systemName: "pencil.tip.crop.circle")
          }.buttonStyle(IconStyle(active: rec.drawing, size: 34)).disabled(
            rec.phase != "Recording"
          ).help("Draw on screen  \(Hotkeys.Action.draw.label)").accessibilityLabel(
            "Draw on screen")
          Button {
            asking = true
          } label: {
            Image(systemName: "trash")
          }.buttonStyle(IconStyle(size: 34)).disabled(!stoppable).help("Discard recording")
            .accessibilityLabel("Discard recording")
        }
      }.padding(9).glass(26, floating: true)
    }.fixedSize().foregroundStyle(.white).preferredColorScheme(.dark).tint(accent)
      .onChange(of: rec.phase) {
        if !stoppable { asking = false }
        if rec.phase == "Ready" { known = true }
      }
  }
  private var stoppable: Bool {
    ["Recording", "Paused"].contains(rec.phase) || rec.phase.hasPrefix("Starting in")
  }
  private var label: String {
    switch rec.phase {
    case "Paused": "Paused"
    default: rec.phase
    }
  }
}

/// Shows recording controls, the drawing layer, the camera bubble and the countdown.
@MainActor final class Hud {
  let rec: Recorder
  let pen = Pen()
  private var bar: FloatPanel?
  private var canvas: FloatPanel?
  private var bubble: FloatPanel?
  private var count: FloatPanel?
  private var keys: KeyWatcher?
  private var watch: Any?
  private var hidden = [NSWindow]()
  init(_ rec: Recorder) {
    self.rec = rec
    watch = rec.objectWillChange.sink { [weak self] _ in
      DispatchQueue.main.async { self?.sync() }
    }
  }
  private var screen: NSScreen {
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    let f = rec.bounds
    let flipped = CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height)
    return NSScreen.screens.max {
      let a = $0.frame.intersection(flipped)
      let b = $1.frame.intersection(flipped)
      return a.width * a.height < b.width * b.height
    } ?? NSScreen.main ?? NSScreen.screens[0]
  }
  func sync() {
    if rec.phase == "Preparing", bar == nil { return }
    let active = rec.busy
    for a in [Hotkeys.Action.pause, .draw, .clear] { Hotkeys.shared.set(a, active) }
    guard active else {
      close()
      return
    }
    let s = screen
    if bar == nil {
      // Hide the main window so it does not cover the recorded content.
      hidden = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) && $0.canBecomeMain }
      for w in hidden { w.orderOut(nil) }
      let host = NSHostingView(rootView: ControlBar(rec: rec, pen: pen))
      host.sizingOptions = [.intrinsicContentSize]
      let p = FloatPanel(
        CGRect(x: s.visibleFrame.midX - 430, y: s.visibleFrame.minY + 18, width: 860, height: 180),
        level: .init(NSWindow.Level.screenSaver.rawValue + 1))
      let root = NSView(frame: CGRect(x: 0, y: 0, width: 860, height: 180))
      host.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(host)
      NSLayoutConstraint.activate([
        host.centerXAnchor.constraint(equalTo: root.centerXAnchor),
        host.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      ])
      p.contentView = root
      p.isMovableByWindowBackground = true
      p.orderFrontRegardless()
      bar = p
    }
    if rec.phase.hasPrefix("Starting in") {
      if count == nil {
        let p = FloatPanel(
          CGRect(x: s.frame.midX - 120, y: s.frame.midY - 120, width: 240, height: 240),
          level: .screenSaver)
        p.ignoresMouseEvents = true
        p.contentView = NSHostingView(rootView: Countdown(rec: rec))
        p.orderFrontRegardless()
        count = p
      }
    } else {
      count?.orderOut(nil)
      count = nil
    }
    if let preview = rec.cameraPreview {
      if bubble == nil {
        let p = FloatPanel(
          CGRect(x: s.visibleFrame.maxX - 184, y: s.visibleFrame.minY + 24, width: 160, height: 160),
          level: .floating)
        p.isMovableByWindowBackground = true
        p.contentView = NSHostingView(
          rootView: CameraPreview(preview: preview).clipShape(Circle())
            .overlay(Circle().stroke(.white.opacity(0.5), lineWidth: 2)))
        p.orderFrontRegardless()
        bubble = p
      }
    } else {
      bubble?.orderOut(nil)
      bubble = nil
    }
    if rec.phase == "Recording" {
      if canvas == nil {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let p = FloatPanel(s.frame, level: .screenSaver)
        p.contentView = DrawingView(
          rec, pen,
          CGRect(
            x: s.frame.minX, y: top - s.frame.maxY, width: s.frame.width, height: s.frame.height))
        p.orderFrontRegardless()
        canvas = p
        bar?.orderFrontRegardless()
      }
      canvas?.ignoresMouseEvents = !rec.drawing
      canvas?.contentView?.needsDisplay = true
      if rec.showKeys, keys == nil {
        let k = KeyWatcher { [weak rec] in rec?.press($0) }
        if k.start() { keys = k }
      }
    } else {
      closeCanvas()
      keys?.stop()
      keys = nil
    }
  }
  private func closeCanvas() {
    (canvas?.contentView as? DrawingView)?.close()
    canvas?.orderOut(nil)
    canvas = nil
  }
  private func close() {
    closeCanvas()
    for p in [bar, bubble, count] { p?.orderOut(nil) }
    if bar != nil {
      for w in hidden { w.makeKeyAndOrderFront(nil) }
      if !hidden.isEmpty { NSApp.activate(ignoringOtherApps: true) }
      hidden = []
    }
    bar = nil
    bubble = nil
    count = nil
    keys?.stop()
    keys = nil
  }
}

// MARK: Area selection

struct AreaView: View {
  let select: (CGRect?) -> Void
  @State var rect: CGRect
  @State private var origin: CGRect?
  var body: some View {
    GeometryReader { geo in
      ZStack(alignment: .topLeading) {
        Path { p in
          p.addRect(CGRect(origin: .zero, size: geo.size))
          p.addRect(rect)
        }.fill(.black.opacity(0.45), style: FillStyle(eoFill: true))
        Rectangle().stroke(.white, lineWidth: 2).frame(width: rect.width, height: rect.height)
          .offset(x: rect.minX, y: rect.minY)
        VStack(spacing: 10) {
          Text(
            rect.isEmpty
              ? "Drag to select the area to record"
              : "\(Int(rect.width)) × \(Int(rect.height))"
          ).font(.system(size: 15, weight: .semibold)).monospacedDigit()
          HStack {
            Button("Cancel") { select(nil) }.buttonStyle(PillStyle(fill: .white.opacity(0.16)))
              .keyboardShortcut(.cancelAction)
            Button("Use this area") { select(rect) }.buttonStyle(PillStyle(fill: accent))
              .keyboardShortcut(.defaultAction).disabled(rect.width < 80 || rect.height < 80)
          }
        }.padding(16).glass(22, floating: true)
          .foregroundStyle(.white)
          .position(x: geo.size.width / 2, y: 100)
      }.contentShape(Rectangle()).gesture(
        DragGesture(minimumDistance: 1).onChanged { g in
          let full = CGRect(origin: .zero, size: geo.size)
          if origin == nil { origin = rect.contains(g.startLocation) ? rect : .zero }
          if let o = origin, !o.isEmpty {
            // Dragging inside the selection moves it.
            rect.origin = CGPoint(
              x: min(max(0, o.minX + g.translation.width), full.width - o.width),
              y: min(max(0, o.minY + g.translation.height), full.height - o.height))
          } else {
            rect = CGRect(
              x: g.startLocation.x, y: g.startLocation.y, width: g.translation.width,
              height: g.translation.height
            ).standardized.intersection(full).integral
          }
        }.onEnded { _ in origin = nil })
    }.ignoresSafeArea().preferredColorScheme(.dark)
  }
}
final class AreaPanel: NSPanel {
  private static var open: AreaPanel?
  override var canBecomeKey: Bool { true }
  @MainActor static func pick(
    on id: CGDirectDisplayID, current: CGRect, done: @escaping (CGRect?) -> Void
  ) {
    guard
      let screen = NSScreen.screens.first(where: {
        $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 == id
      })
    else {
      done(nil)
      return
    }
    let win = AreaPanel(
      contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    win.level = .screenSaver
    win.backgroundColor = .clear
    win.isOpaque = false
    win.isReleasedWhenClosed = false
    win.contentView = NSHostingView(
      rootView: AreaView(
        select: { r in
          open?.orderOut(nil)
          open = nil
          done(r)
        }, rect: current))
    open = win
    win.makeKeyAndOrderFront(nil)
  }
}
