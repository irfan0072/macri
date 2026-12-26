import AVFoundation
import Combine
import ScreenCaptureKit
import SwiftUI

/// State behind the floating recording widget.
@MainActor final class Launcher: ObservableObject {
  enum Tray: Equatable { case source, options, notice(String, Access) }
  let rec: Recorder
  @Published var target: Target {
    didSet { UserDefaults.standard.set(target.rawValue, forKey: "target") }
  }
  @Published var shots = [String: NSImage]()
  @Published var mics = [AVCaptureDevice]()
  @Published var cams = [AVCaptureDevice]()
  @Published var tray: Tray?
  @Published var tour: Int?
  @Published private(set) var visible = false
  /// Opens the video library.
  var library: () -> Void = {}
  /// Called when the person closes the widget without recording.
  var closed: () -> Void = {}
  /// Called when macOS has not allowed screen recording yet.
  var needsSetup: () -> Void = {}
  private var panel: LauncherPanel?
  private var watch: Any?
  private var settle: Task<Void, Never>?
  static let size = CGSize(width: 860, height: 560)

  init(_ rec: Recorder) {
    self.rec = rec
    target =
      UserDefaults.standard.string(forKey: "target").flatMap(Target.init) ?? .screen
  }
  static let stops = [
    TourStop(
      id: "target", title: "Choose what to record",
      text: "Your whole screen, one window, or an area you draw with the mouse."),
    TourStop(
      id: "inputs", title: "Add your voice and face",
      text: "Click to turn the microphone, Mac sound or camera on. Purple means on."),
    TourStop(
      id: "record", title: "Press Record",
      text: "You get a short countdown. Press \(Hotkeys.Action.record.label) in any app to start or stop. Your video then opens for editing."),
  ]
  var ready: Bool {
    switch target {
    case .screen: rec.display != nil
    case .window: rec.window != nil
    case .area: rec.display != nil && rec.area != nil
    }
  }
  /// What the chosen target is called right now.
  func title(_ t: Target) -> String {
    guard t == target else { return t.label }
    if t == .window, let app = rec.window?.owningApplication?.applicationName { return app }
    if t == .area, let a = rec.area { return "\(Int(a.width)) × \(Int(a.height))" }
    return t.label
  }

  // MARK: Window

  func show() {
    guard !rec.busy else { return }
    if panel == nil {
      let p = LauncherPanel(CGRect(origin: .zero, size: Self.size), level: .floating)
      // Unlike the recording controls, this may be shown when someone shares their screen.
      p.sharingType = .readOnly
      p.isMovableByWindowBackground = true
      p.escape = { [weak self] in self?.escape() }
      p.contentView = NSHostingView(rootView: LauncherView(model: self, rec: rec))
      p.animationBehavior = .utilityWindow
      panel = p
      watch = NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: p)
        .sink { [weak self] _ in MainActor.assumeIsolated { self?.keepOnScreen() } }
    }
    if !visible, let panel {
      let mouse = NSEvent.mouseLocation
      let s = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
      if let f = s?.visibleFrame {
        panel.setFrameOrigin(CGPoint(x: f.midX - Self.size.width / 2, y: f.minY + 14))
      }
    }
    visible = true
    panel?.makeKeyAndOrderFront(nil)
    Task { await refresh() }
  }
  func hide() {
    visible = false
    tray = nil
    panel?.orderOut(nil)
  }
  /// The panel is taller than the bar, so its trays need room above.
  private func keepOnScreen() {
    settle?.cancel()
    settle = Task {
      while NSEvent.pressedMouseButtons != 0 {
        try? await Task.sleep(for: .milliseconds(60))
        if Task.isCancelled { return }
      }
      guard let panel, visible, let f = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
      var r = panel.frame
      r.origin.x = max(f.minX - 40, min(r.minX, f.maxX - r.width + 40))
      r.origin.y = max(f.minY, min(r.minY, f.maxY - r.height))
      if r != panel.frame { panel.setFrame(r, display: true, animate: true) }
    }
  }
  func close() {
    hide()
    closed()
  }
  private func escape() {
    if tour != nil { endTour() } else if tray != nil { tray = nil } else { close() }
  }

  // MARK: Actions

  func start() {
    guard CGPreflightScreenCaptureAccess() else {
      hide()
      needsSetup()
      return
    }
    guard ready else {
      choose(target)
      return
    }
    endTour()
    rec.persist()
    hide()
    Task { await rec.record() }
  }
  /// Starts at once with the last choices, or opens the widget when something is missing.
  func quickStart() {
    Task {
      if CGPreflightScreenCaptureAccess(), !ready { await refresh() }
      if ready && CGPreflightScreenCaptureAccess() {
        start()
      } else if CGPreflightScreenCaptureAccess() {
        show()
        choose(target)
      } else {
        needsSetup()
      }
    }
  }
  func choose(_ t: Target) {
    let again = target == t
    target = t
    pick()
    switch t {
    case .area: selectArea()
    case .window: tray = again && tray == .source ? nil : .source
    case .screen: tray = rec.sources.count > 1 && !(again && tray == .source) ? .source : nil
    }
    if tray == .source { Task { await pictures() } }
  }
  func use(_ source: String) {
    rec.source = source
    rec.area = nil
    tray = nil
  }
  func toggle(_ tray: Tray) { self.tray = self.tray == tray ? nil : tray }
  /// Asks for access when a device is turned on, not in the middle of a countdown.
  func toggle(_ access: Access) {
    let key: ReferenceWritableKeyPath<Recorder, Bool> = access == .camera ? \.webcam : \.mic
    if case .notice = tray { tray = nil }
    if rec[keyPath: key] {
      rec[keyPath: key] = false
      return
    }
    switch access.state {
    case .allowed: rec[keyPath: key] = true
    case .unasked:
      access.request { [self] ok in
        rec[keyPath: key] = ok
        reloadDevices()
      }
    case .denied: tray = .notice("macOS is blocking the \(access.name.lowercased()).", access)
    }
  }
  func beginTour() {
    tray = nil
    tour = 0
  }
  func endTour() {
    tour = nil
    UserDefaults.standard.set(true, forKey: "tour.recorder")
  }

  // MARK: Sources

  func reloadDevices() {
    mics = Mic.devices
    cams = FaceCamera.devices
  }
  func refresh() async {
    reloadDevices()
    guard CGPreflightScreenCaptureAccess(), !rec.busy else { return }
    await rec.reload()
    pick()
    if tray == .source { await pictures() }
  }
  /// Selects a sensible source for the chosen target.
  func pick() {
    if target == .window {
      if rec.window == nil { rec.source = rec.windows.first.map { "w\($0.windowID)" } ?? "" }
    } else if rec.display == nil {
      rec.source = rec.sources.first.map { "d\($0.displayID)" } ?? ""
    }
    if target != .area { rec.area = nil }
  }
  func selectArea() {
    tray = nil
    guard let d = rec.display else { return }
    let old = rec.area?.offsetBy(dx: -d.frame.minX, dy: -d.frame.minY) ?? .zero
    AreaPanel.pick(on: d.displayID, current: old) { [self] r in
      if let r {
        rec.area = r.offsetBy(dx: d.frame.minX, dy: d.frame.minY)
      } else if rec.area == nil {
        target = .screen
      }
      panel?.makeKeyAndOrderFront(nil)
    }
  }
  private func pictures() async {
    if target == .window {
      for w in rec.windows.prefix(24) {
        guard tray == .source else { return }
        await shot("w\(w.windowID)", .init(desktopIndependentWindow: w))
      }
    } else {
      for d in rec.sources { await shot("d\(d.displayID)", .init(display: d, excludingWindows: [])) }
    }
  }
  private func shot(_ id: String, _ filter: SCContentFilter) async {
    let c = SCStreamConfiguration()
    let r = filter.contentRect
    let k = min(1, 420 / max(r.width, r.height, 1))
    c.width = max(2, Int(r.width * k))
    c.height = max(2, Int(r.height * k))
    c.showsCursor = false
    if let image = try? await SCScreenshotManager.captureImage(
      contentFilter: filter, configuration: c)
    {
      shots[id] = NSImage(cgImage: image, size: .zero)
    }
  }
}
/// Takes keys for Escape without bringing the whole app forward.
final class LauncherPanel: FloatPanel {
  var escape: () -> Void = {}
  override var canBecomeKey: Bool { true }
  override func cancelOperation(_ sender: Any?) { escape() }
}

struct LauncherView: View {
  @ObservedObject var model: Launcher
  @ObservedObject var rec: Recorder
  @Environment(\.accessibilityReduceMotion) private var still

  private func screenName(_ d: SCDisplay) -> String {
    NSScreen.screens.first {
      $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 == d.displayID
    }?.localizedName ?? "Display"
  }
  private func source(_ id: String, _ title: String, _ detail: String) -> some View {
    Button {
      model.use(id)
    } label: {
      VStack(alignment: .leading, spacing: 5) {
        Color.black.opacity(0.35).frame(height: 88).overlay {
          if let i = model.shots[id] {
            Image(nsImage: i).resizable().scaledToFit().padding(4)
          } else {
            Image(systemName: model.target.symbol).font(.title2).foregroundStyle(.tertiary)
          }
        }.clipShape(RoundedRectangle(cornerRadius: 8))
        Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
      }.padding(7).background(
        rec.source == id ? accent.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 12)
      ).overlay(
        RoundedRectangle(cornerRadius: 12).stroke(rec.source == id ? accent : .clear, lineWidth: 1.5)
      ).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
  @ViewBuilder private var tray: some View {
    if let i = model.tour {
      TourCard(
        stop: Launcher.stops[i], index: i, count: Launcher.stops.count,
        next: {
          if i == Launcher.stops.count - 1 { model.endTour() } else { model.tour = i + 1 }
        }, skip: model.endTour
      ).glass(22, floating: true)
    } else if let error = rec.error {
      HStack(spacing: 10) {
        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        Text(error).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        Button {
          rec.error = nil
        } label: {
          Image(systemName: "xmark")
        }.buttonStyle(IconStyle(size: 22)).accessibilityLabel("Dismiss")
      }.padding(14).frame(maxWidth: 520).glass(18, floating: true)
    } else {
      switch model.tray {
      case .source:
        VStack(alignment: .leading, spacing: 10) {
          HStack {
            Text(model.target == .window ? "Which window?" : "Which screen?").font(
              .system(size: 15, weight: .bold))
            Spacer()
            Button {
              Task { await model.refresh() }
            } label: {
              Image(systemName: "arrow.clockwise")
            }.buttonStyle(IconStyle(size: 26)).help("Look again").accessibilityLabel("Refresh")
          }
          if model.target == .window && rec.windows.isEmpty {
            Text("No open windows found. Open the app you want to record, then refresh.")
              .foregroundStyle(.secondary).font(.system(size: 13)).padding(.bottom, 8)
          }
          ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
              if model.target == .window {
                ForEach(rec.windows, id: \.windowID) { w in
                  source(
                    "w\(w.windowID)", w.owningApplication?.applicationName ?? "", w.title ?? "")
                }
              } else {
                ForEach(rec.sources, id: \.displayID) { d in
                  source("d\(d.displayID)", screenName(d), "\(d.width) × \(d.height)")
                }
              }
            }
          }.frame(height: trayHeight)
        }.padding(16).frame(width: 660).glass(24, floating: true)
      case .options:
        RecordingOptions(rec: rec).scrollContentBackground(.hidden).glass(24, floating: true)
      case .notice(let text, let access):
        HStack(spacing: 12) {
          Image(systemName: "lock.fill").foregroundStyle(.yellow)
          Text(text).font(.system(size: 13))
          Button("Open Settings") { access.openSettings() }.buttonStyle(PillStyle(fill: accent))
        }.padding(12).padding(.leading, 6).glass(20, floating: true)
      case nil: EmptyView()
      }
    }
  }
  private var trayHeight: Double {
    let n = model.target == .window ? rec.windows.count : rec.sources.count
    return n == 0 ? 0 : n <= 4 ? 144 : 296
  }
  private func faded(_ i: Int) -> Double { model.tour.map { $0 == i ? 1 : 0.25 } ?? 1 }

  private func item(_ symbol: String, _ label: String, on: Bool, _ action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      VStack(spacing: 4) {
        Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(height: 22)
        Text(label).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.tail)
      }.frame(width: 66, height: 52)
    }.buttonStyle(TileStyle(on: on)).accessibilityLabel(label).accessibilityValue(on ? "On" : "Off")
  }
  private func device(
    _ symbol: String, _ label: String, on: Bool, devices: [AVCaptureDevice],
    choice: Binding<String>, _ action: @escaping () -> Void
  ) -> some View {
    item(symbol, label, on: on, action).overlay(alignment: .topTrailing) {
      if on && devices.count > 1 {
        Menu {
          Picker(label, selection: choice) {
            Text("Default").tag("")
            ForEach(devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
          }.pickerStyle(.inline).labelsHidden()
        } label: {
          Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 18, height: 18)
          .padding(2).accessibilityLabel("Choose \(label.lowercased())")
      }
    }
  }
  private var line: some View {
    Rectangle().fill(.white.opacity(0.14)).frame(width: 1, height: 34).padding(.horizontal, 5)
  }
  private var bar: some View {
    HStack(spacing: 3) {
      Button(action: model.close) { Image(systemName: "xmark") }.buttonStyle(IconStyle(size: 26))
        .help("Close  esc").accessibilityLabel("Close").opacity(faded(-1)).padding(.trailing, 4)
      HStack(spacing: 3) {
        ForEach(Target.allCases, id: \.self) { t in
          item(t.symbol, model.title(t), on: model.target == t) { model.choose(t) }
            .help(t == .screen ? "Record everything on the screen" : t == .window ? "Record one app window" : "Record an area you select")
        }
      }.opacity(faded(0))
      line
      HStack(spacing: 3) {
        device(
          rec.mic ? "mic.fill" : "mic.slash", "Mic", on: rec.mic, devices: model.mics,
          choice: $rec.micDevice
        ) { model.toggle(.mic) }.help("Record your voice")
        item(rec.audio ? "speaker.wave.2.fill" : "speaker.slash", "Mac sound", on: rec.audio) {
          rec.audio.toggle()
        }.help("Record sound played by this Mac")
        device(
          rec.webcam ? "video.fill" : "video.slash", "Camera", on: rec.webcam, devices: model.cams,
          choice: $rec.cameraDevice
        ) { model.toggle(.camera) }.help("Show your face in the corner")
      }.opacity(faded(1))
      line
      HStack(spacing: 3) {
        item("slider.horizontal.3", "Options", on: model.tray == .options) { model.toggle(.options) }
        item("square.grid.2x2", "Videos", on: false, model.library).help("Open your videos")
      }.opacity(faded(-1))
      Button(action: model.start) {
        HStack(spacing: 8) {
          Circle().fill(.white).frame(width: 12, height: 12)
          Text("Record").font(.system(size: 15, weight: .bold))
        }.frame(width: 112, height: 52)
      }.buttonStyle(RecordStyle()).help("Start recording  \(Hotkeys.Action.record.label)")
        .accessibilityLabel("Start recording").padding(.leading, 8).opacity(faded(2))
    }.padding(9)
  }
  var body: some View {
    VStack(spacing: 12) {
      Spacer(minLength: 0)
      tray.transition(.scale(scale: 0.96, anchor: .bottom).combined(with: .opacity))
      bar.fixedSize().glass(26, floating: true)
    }.padding(.bottom, 14).frame(width: Launcher.size.width, height: Launcher.size.height)
      .foregroundStyle(.white).tint(accent).preferredColorScheme(.dark)
      .animation(still ? nil : .snappy(duration: 0.24), value: model.tray)
      .animation(still ? nil : .snappy(duration: 0.24), value: model.tour)
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      ) { _ in if model.visible { Task { await model.refresh() } } }
  }
}
struct TileStyle: ButtonStyle {
  let on: Bool
  @State private var hover = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.foregroundStyle(on ? .white : .white.opacity(0.75))
      .background(
        on ? accent.opacity(0.75) : .white.opacity(configuration.isPressed ? 0.16 : hover ? 0.09 : 0),
        in: RoundedRectangle(cornerRadius: 15, style: .continuous)
      ).contentShape(Rectangle()).onHover { hover = $0 }
      .animation(.easeOut(duration: 0.12), value: hover)
  }
}
struct RecordStyle: ButtonStyle {
  @State private var hover = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.foregroundStyle(.white)
      .background(
        LinearGradient(
          colors: [Color(red: 1, green: 0.36, blue: 0.36), Color(red: 0.88, green: 0.16, blue: 0.22)],
          startPoint: .top, endPoint: .bottom),
        in: RoundedRectangle(cornerRadius: 17, style: .continuous)
      ).brightness(hover ? 0.06 : 0).scaleEffect(configuration.isPressed ? 0.97 : 1)
      .contentShape(Rectangle()).onHover { hover = $0 }
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}
