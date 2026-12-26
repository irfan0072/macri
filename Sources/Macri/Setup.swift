import AVFoundation
import SwiftUI

/// A macOS privacy permission Macri can use.
enum Access: Equatable, CaseIterable {
  case screen, mic, camera, keys
  enum State { case allowed, denied, unasked }
  var name: String {
    switch self {
    case .screen: "Screen recording"
    case .mic: "Microphone"
    case .camera: "Camera"
    case .keys: "Keyboard shortcuts"
    }
  }
  var state: State {
    switch self {
    case .screen: CGPreflightScreenCaptureAccess() ? .allowed : .unasked
    case .keys: CGPreflightListenEventAccess() ? .allowed : .unasked
    case .mic, .camera:
      switch AVCaptureDevice.authorizationStatus(for: self == .mic ? .audio : .video) {
      case .authorized: .allowed
      case .notDetermined: .unasked
      default: .denied
      }
    }
  }
  func request(_ done: @escaping @MainActor (Bool) -> Void = { _ in }) {
    switch self {
    case .screen: _ = CGRequestScreenCaptureAccess()
    case .keys: _ = CGRequestListenEventAccess()
    case .mic, .camera:
      AVCaptureDevice.requestAccess(for: self == .mic ? .audio : .video) { ok in
        DispatchQueue.main.async { done(ok) }
      }
    }
  }
  func openSettings() {
    let page =
      switch self {
      case .screen: "Privacy_ScreenCapture"
      case .mic: "Privacy_Microphone"
      case .camera: "Privacy_Camera"
      case .keys: "Privacy_ListenEvent"
      }
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + page) {
      NSWorkspace.shared.open(url)
    }
  }
}
func relaunch() {
  let c = NSWorkspace.OpenConfiguration()
  c.createsNewApplicationInstance = true
  NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: c) { _, _ in
    DispatchQueue.main.async { NSApp.terminate(nil) }
  }
}

/// Walks a new person through the permissions, one screen at a time.
@MainActor final class Setup: NSObject, ObservableObject, NSWindowDelegate {
  enum Step: Int, CaseIterable { case welcome, screen, extras, ready }
  @Published var step: Step {
    didSet { UserDefaults.standard.set(step.rawValue, forKey: "setup.step") }
  }
  @Published private(set) var states = [Access: Access.State]()
  var finished: () -> Void = {}
  var allowedMic: () -> Void = {}
  private var window: NSWindow?
  private var timer: Timer?
  static var done: Bool { UserDefaults.standard.bool(forKey: "setup.done") }
  override init() {
    step = Step(rawValue: UserDefaults.standard.integer(forKey: "setup.step")) ?? .welcome
    super.init()
    check()
  }
  var visible: Bool { window?.isVisible == true }
  func show(_ at: Step? = nil) {
    if let at { step = at }
    check()
    // macOS reopens the app after the switch is turned on, so continue from there.
    if step == .screen && states[.screen] == .allowed { step = Self.done ? .ready : .extras }
    if window == nil {
      let w = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 620, height: 560),
        styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
      w.title = "Set up Macri"
      w.titleVisibility = .hidden
      w.titlebarAppearsTransparent = true
      w.isMovableByWindowBackground = true
      w.isOpaque = false
      w.backgroundColor = .clear
      w.isReleasedWhenClosed = false
      w.delegate = self
      w.appearance = NSAppearance(named: .darkAqua)
      w.contentView = NSHostingView(rootView: SetupView(setup: self))
      w.center()
      window = w
    }
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.check() }
    }
  }
  func windowWillClose(_ notification: Notification) { timer?.invalidate() }
  func check() {
    var now = [Access: Access.State]()
    for a in Access.allCases { now[a] = a.state }
    guard now != states else { return }
    let gained = states[.screen] != nil && states[.screen] != .allowed && now[.screen] == .allowed
    states = now
    if gained && step == .screen { next() }
  }
  func ask(_ a: Access) {
    let key = "asked.\(a)"
    let before = UserDefaults.standard.bool(forKey: key)
    UserDefaults.standard.set(true, forKey: key)
    // macOS shows its own question only once. Later presses go straight to Settings.
    if a.state == .denied {
      a.openSettings()
      return
    }
    a.request { [self] ok in
      check()
      if ok && a == .mic { allowedMic() }
    }
    if before && (a == .screen || a == .keys) { a.openSettings() }
  }
  func next() {
    if step == .ready || (step == .screen && Self.done) {
      finish()
    } else if let n = Step(rawValue: step.rawValue + 1) {
      step = n
    }
  }
  func back() { if let b = Step(rawValue: step.rawValue - 1) { step = b } }
  func finish() {
    UserDefaults.standard.set(true, forKey: "setup.done")
    step = .welcome
    timer?.invalidate()
    window?.orderOut(nil)
    finished()
  }
}

struct SetupView: View {
  @ObservedObject var setup: Setup
  @Environment(\.accessibilityReduceMotion) private var still
  @State private var help = false
  private func heading(_ title: String, _ text: String) -> some View {
    VStack(spacing: 8) {
      Text(title).font(.system(size: 27, weight: .bold)).multilineTextAlignment(.center)
      Text(text).font(.system(size: 14)).foregroundStyle(.white.opacity(0.72))
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }.frame(maxWidth: 460)
  }
  private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
    HStack(spacing: 14) {
      Image(systemName: symbol).font(.system(size: 19, weight: .medium)).foregroundStyle(accent)
        .frame(width: 30)
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.system(size: 14, weight: .semibold))
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
      }
      Spacer()
    }
  }
  private var welcome: some View {
    VStack(spacing: 26) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 92, height: 92)
      heading("Welcome to Macri", "Record your screen and turn it into a polished video.")
      VStack(spacing: 14) {
        point("record.circle", "Record", "Your screen, voice and face")
        point("pencil.tip.crop.circle", "Draw", "Point things out while you talk")
        point("wand.and.stars", "Polish", "Zooms, captions and backgrounds in a click")
      }.padding(18).frame(width: 400).pane(18)
    }
  }
  /// Shows what the switch in System Settings looks like.
  private var sample: some View {
    HStack(spacing: 10) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26)
      Text("Macri").font(.system(size: 13, weight: .medium))
      Spacer()
      Capsule().fill(setup.states[.screen] == .allowed ? .green : accent).frame(width: 34, height: 20)
        .overlay(alignment: .trailing) { Circle().fill(.white).padding(2) }
    }.padding(.horizontal, 12).padding(.vertical, 9)
      .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
      .accessibilityHidden(true)
  }
  private func numbered(_ n: Int, _ text: String) -> some View {
    HStack(spacing: 12) {
      Text("\(n)").font(.system(size: 12, weight: .bold)).frame(width: 24, height: 24)
        .background(accent.opacity(0.5), in: Circle())
      Text(text).font(.system(size: 13))
      Spacer()
    }
  }
  private var screen: some View {
    VStack(spacing: 22) {
      Image(systemName: "rectangle.inset.filled.badge.record").font(
        .system(size: 50, weight: .light)
      ).foregroundStyle(accent)
      heading(
        "Let Macri see your screen",
        "macOS asks you to approve this once. Recordings stay on this Mac.")
      VStack(alignment: .leading, spacing: 12) {
        numbered(1, "Press Allow, then Open System Settings.")
        numbered(2, "Turn on the switch next to Macri.")
        sample.padding(.leading, 36)
        numbered(3, "Choose Quit & Reopen. Macri continues here.")
      }.padding(18).frame(width: 440).pane(18)
      VStack(spacing: 6) {
        Button(help ? "Hide help" : "The switch is on, but nothing happens") {
          withAnimation(.snappy) { help.toggle() }
        }.buttonStyle(.plain).foregroundStyle(.secondary).font(.system(size: 12)).underline()
        if help {
          VStack(spacing: 8) {
            Text(
              "Press Reopen Macri. If that does not help, select Macri in the list, remove it with the − button, then press Allow again."
            ).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
              .fixedSize(horizontal: false, vertical: true)
            Button("Reopen Macri") { relaunch() }.buttonStyle(PillStyle())
          }.frame(width: 420)
        }
      }
    }
  }
  private func row(_ a: Access, _ symbol: String, _ text: String) -> some View {
    let state = setup.states[a] ?? .unasked
    return HStack(spacing: 14) {
      Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(accent).frame(width: 30)
      VStack(alignment: .leading, spacing: 2) {
        Text(a.name).font(.system(size: 14, weight: .semibold))
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer()
      if state == .allowed {
        Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(
          .system(size: 13, weight: .medium))
      } else {
        Button(state == .denied ? "Open Settings" : "Allow") { setup.ask(a) }.buttonStyle(
          PillStyle(fill: .white.opacity(0.16))
        ).accessibilityLabel("Allow \(a.name.lowercased())")
      }
    }.padding(14).pane(14)
  }
  private var extras: some View {
    VStack(spacing: 22) {
      heading("Add your voice and face", "All of these are optional. You can turn them on later.")
      VStack(spacing: 10) {
        row(.mic, "mic.fill", "Talk while you record")
        row(.camera, "video.fill", "Show yourself in a corner of the video")
        row(.keys, "keyboard", "Show shortcuts like ⌘C in the video. Ordinary typing is never saved.")
      }.frame(width: 480)
    }
  }
  private var ready: some View {
    VStack(spacing: 24) {
      Image(systemName: "checkmark.seal.fill").font(.system(size: 56)).foregroundStyle(.green)
      heading("You are ready", "Macri lives in a small bar at the bottom of your screen.")
      VStack(spacing: 14) {
        point("menubar.rectangle", "Menu bar", "Macri is always one click away at the top")
        point("command", Hotkeys.Action.record.label, "Starts or stops a recording in any app")
        point("square.grid.2x2", "Videos", "Everything you record is saved there")
      }.padding(18).frame(width: 420).pane(18)
    }
  }
  private var main: String {
    switch setup.step {
    case .welcome: "Get started"
    case .screen: setup.states[.screen] == .allowed ? "Continue" : "Allow"
    case .extras: "Continue"
    case .ready: "Open the recorder"
    }
  }
  var body: some View {
    VStack(spacing: 0) {
      Group {
        switch setup.step {
        case .welcome: welcome
        case .screen: screen
        case .extras: extras
        case .ready: ready
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity).id(setup.step)
        .transition(.move(edge: .trailing).combined(with: .opacity))
      ZStack {
        HStack(spacing: 7) {
          ForEach(Setup.Step.allCases, id: \.self) { s in
            Capsule().fill(s == setup.step ? accent : .white.opacity(0.22)).frame(
              width: s == setup.step ? 20 : 7, height: 7)
          }
        }.accessibilityElement().accessibilityLabel(
          "Step \(setup.step.rawValue + 1) of \(Setup.Step.allCases.count)")
        HStack {
          if setup.step != .welcome {
            Button("Back", action: setup.back).buttonStyle(PillStyle(fill: .clear))
          }
          Spacer()
          Button(main) {
            if setup.step == .screen && setup.states[.screen] != .allowed {
              setup.ask(.screen)
            } else {
              setup.next()
            }
          }.buttonStyle(PillStyle(fill: accent)).keyboardShortcut(.defaultAction)
        }
      }.padding(.horizontal, 26).padding(.bottom, 22)
    }.padding(.top, 30).frame(width: 620, height: 560)
      .background {
        ZStack {
          Frost()
          Backdrop().opacity(0.78)
        }.ignoresSafeArea()
      }
      .animation(still ? nil : .snappy(duration: 0.3), value: setup.step)
      .foregroundStyle(.white).tint(accent).preferredColorScheme(.dark)
  }
}
