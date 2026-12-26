import AVKit
import SwiftUI

extension Notification.Name {
  static let tour = Notification.Name("org.macru.tour")
}
struct ExportSheet: View {
  @ObservedObject var ed: Editor
  let p: Project
  @Environment(\.dismiss) private var dismiss
  private var size: CGSize {
    // The preview is capped, so describe its shape at the chosen size.
    let s = ed.stage.size
    let k = Double(ed.options.limit) / max(s.width, s.height)
    return CGSize(width: s.width * k, height: s.height * k)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("Export").font(.system(size: 20, weight: .bold))
      HStack(spacing: 10) {
        ForEach([false, true], id: \.self) { gif in
          Button {
            ed.options.gif = gif
          } label: {
            VStack(spacing: 5) {
              Image(systemName: gif ? "photo.stack" : "film").font(.system(size: 20))
              Text(gif ? "GIF" : "Video").font(.system(size: 13, weight: .semibold))
              Text(gif ? "Short loop, no sound" : "MP4, plays everywhere").font(.system(size: 11))
                .foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).padding(.vertical, 6)
          }.buttonStyle(PillStyle(active: ed.options.gif == gif))
        }
      }
      Form {
        Picker("Size", selection: $ed.options.limit) {
          if ed.options.gif {
            Text("Small").tag(640)
            Text("Medium").tag(960)
            Text("Large").tag(1280)
          } else {
            Text("720p").tag(1280)
            Text("1080p").tag(1920)
            Text("1440p").tag(2560)
            Text("4K").tag(3840)
          }
        }
        if !ed.options.gif {
          Picker("Smoothness", selection: $ed.options.fps) {
            Text("30 fps").tag(30)
            Text("60 fps").tag(60)
          }
          Picker("File", selection: $ed.options.hevc) {
            Text("Most compatible (H.264)").tag(false)
            Text("Smaller file (HEVC)").tag(true)
          }
        }
        LabeledContent(
          "Result",
          value: "Up to \(Int(size.width.rounded())) × \(Int(size.height.rounded())), \(shortTime(p.duration))")
      }.formStyle(.columns)
      if ed.options.gif && p.duration > 60 {
        Text("GIFs can be up to 60 seconds. Trim the video or export MP4.").foregroundStyle(.orange)
          .font(.system(size: 12))
      }
      HStack {
        Button("Cancel") { dismiss() }.buttonStyle(PillStyle()).keyboardShortcut(.cancelAction)
        Spacer()
        Button("Copy to clipboard") {
          dismiss()
          ed.export(copy: true)
        }.buttonStyle(PillStyle())
        Button("Save…") {
          dismiss()
          DispatchQueue.main.async { ed.export() }
        }.buttonStyle(PillStyle(fill: accent)).keyboardShortcut(.defaultAction)
      }.disabled(ed.options.gif && p.duration > 60)
    }.padding(24).frame(width: 430).preferredColorScheme(.dark)
      .onChange(of: ed.options.gif) { ed.options.limit = ed.options.gif ? 960 : 1920 }
  }
}

struct EditorScreen: View {
  @ObservedObject var ed: Editor
  let p: Project
  let close: () -> Void
  @State private var exporting = false
  @State private var touring = false
  @AppStorage("tour.editor") private var toured = false
  private var bar: some View {
    HStack(spacing: 8) {
      Button(action: close) { Label("Videos", systemImage: "chevron.left") }.buttonStyle(PillStyle())
      TextField(
        "Name", text: Binding(get: { p.name ?? "" }, set: { v in ed.edit { $0.name = v } })
      ).textFieldStyle(.plain).font(.system(size: 14, weight: .semibold)).frame(maxWidth: 260)
        .padding(.leading, 6)
      Spacer()
      Button(action: ed.back) { Image(systemName: "arrow.uturn.backward") }.buttonStyle(IconStyle())
        .disabled(ed.undo.isEmpty).keyboardShortcut("z").help("Undo  ⌘Z").accessibilityLabel("Undo")
      Button(action: ed.forward) { Image(systemName: "arrow.uturn.forward") }.buttonStyle(
        IconStyle()
      ).disabled(ed.redo.isEmpty).keyboardShortcut("z", modifiers: [.command, .shift]).help(
        "Redo  ⇧⌘Z"
      ).accessibilityLabel("Redo")
      Menu {
        Button("Save a copy…", action: ed.saveCopy).keyboardShortcut("s")
        Button("Save captions as SRT…", action: ed.saveSRT).disabled((p.captions ?? []).isEmpty)
        Button("Take the tour") { touring = true }
        Button("Show original video in Finder") {
          NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p.path)])
        }
      } label: {
        Image(systemName: "ellipsis.circle").foregroundStyle(.white)
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 30).accessibilityLabel(
        "More")
      Button {
        ed.player.pause()
        exporting = true
      } label: {
        Label("Export", systemImage: "square.and.arrow.up")
      }.buttonStyle(PillStyle(fill: accent)).keyboardShortcut("e").help("Export  ⌘E")
        .tourStop("export")
    }.padding(.leading, 78).padding(.trailing, 14).padding(.vertical, 9)
  }
  var body: some View {
    VStack(spacing: 10) {
      bar
      HStack(spacing: 10) {
        Preview(ed: ed, head: ed.head).padding(.leading, 6).frame(
          minWidth: 380, maxWidth: .infinity, maxHeight: .infinity
        ).tourStop("preview")
        Inspector(ed: ed, p: p)
      }.padding(.horizontal, 10).frame(minHeight: 300, maxHeight: .infinity)
      Timeline(ed: ed, p: p).frame(height: Timeline.height(p)).pane().padding(.horizontal, 10)
        .padding(.bottom, 10).tourStop("timeline")
    }.ignoresSafeArea(.container, edges: .top)
      .disabled(ed.progress != nil)
      .background(Backdrop(colors: (p.colors ?? palettes[min(p.background, palettes.count - 1)]).map(hexColor)))
      .sheet(isPresented: $exporting) { ExportSheet(ed: ed, p: p) }
      .overlayPreferenceValue(TourKey.self) { anchors in
        if touring {
          TourOverlay(
            stops: TourStop.editor, anchors: anchors,
            running: Binding(
              get: { touring },
              set: { on in
                withAnimation(.easeOut(duration: 0.2)) { touring = on }
                if !on { toured = true }
              }))
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: .tour)) { _ in touring = true }
      .task {
        if !toured {
          try? await Task.sleep(for: .milliseconds(700))
          withAnimation(.easeOut(duration: 0.25)) { touring = true }
        }
      }
      .task {
        // macOS focuses the name first, so Space would replace the name instead of playing.
        for _ in 0..<5 {
          try? await Task.sleep(for: .milliseconds(80))
          for w in NSApp.windows where !(w is NSPanel) && w.firstResponder is NSText {
            w.makeFirstResponder(nil)
          }
        }
      }
  }
}
struct Workspace: View {
  @ObservedObject var rec: Recorder
  @ObservedObject var ed: Editor
  @ObservedObject var library: Library
  var record: () -> Void = {}
  /// The widget shows recording problems itself while it is open.
  var quiet: () -> Bool = { false }
  @State private var monitor: Any?
  private func finish() {
    ed.close()
    Task { await library.reload() }
  }
  /// Plain-key shortcuts must not swallow typing in text fields.
  private func key(_ e: NSEvent) -> NSEvent? {
    guard ed.project != nil, ed.progress == nil, let w = e.window, w.sheetParent == nil,
      w.attachedSheet == nil, !(w is NSPanel), !(w.firstResponder is NSText),
      e.modifierFlags.intersection([.command, .option, .control]).isEmpty
    else { return e }
    let step = e.modifierFlags.contains(.shift) ? 1.0 : 1 / 30.0
    switch Int(e.keyCode) {
    case 49: ed.play()
    case 51, 117: ed.deleteSelection()
    case 123: ed.step(-step)
    case 124: ed.step(step)
    case 53:
      if ed.tool != nil { ed.tool = nil } else { ed.selection = nil }
    default: return e
    }
    return nil
  }
  @ViewBuilder private var status: some View {
    if let progress = ed.progress {
      HStack(spacing: 14) {
        Text("Exporting \(Int(progress * 100))%").monospacedDigit().font(.system(size: 13))
        ProgressView(value: Double(min(1, progress))).frame(width: 220)
        Button("Cancel", action: ed.cancel).buttonStyle(PillStyle())
      }.padding(.leading, 18).padding(8).glass(24)
    } else if let work = ed.work {
      HStack(spacing: 12) {
        ProgressView().controlSize(.small)
        Text(ed.workFraction > 0 ? "\(work)… \(Int(ed.workFraction * 100))%" : work + "…").font(
          .system(size: 13))
        Button("Cancel", action: ed.cancelWork).buttonStyle(PillStyle())
      }.padding(.leading, 16).padding(8).glass(24)
    } else if let file = ed.saved, ed.notice == nil {
      HStack(spacing: 10) {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        Text("Saved " + file.lastPathComponent).font(.system(size: 13)).lineLimit(1).frame(
          maxWidth: 260)
        ShareLink(item: file) { Text("Share") }.buttonStyle(PillStyle())
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
          .buttonStyle(PillStyle())
        Button {
          ed.saved = nil
        } label: {
          Image(systemName: "xmark")
        }.buttonStyle(IconStyle(size: 22)).accessibilityLabel("Dismiss")
      }.padding(.leading, 16).padding(8).glass(24)
    } else if let notice = ed.notice {
      Toast(text: notice) { ed.notice = nil }
        .task(id: notice) {
          try? await Task.sleep(for: .seconds(6))
          if !Task.isCancelled { ed.notice = nil }
        }
    }
  }
  var body: some View {
    ZStack(alignment: .bottom) {
      if let p = ed.project {
        EditorScreen(ed: ed, p: p, close: finish)
      } else {
        Home(library: library, record: record, open: { ed.load($0) }, choose: ed.open)
          .background(Backdrop()).disabled(rec.busy)
      }
      status.padding(.bottom, 24)
    }
    .frame(minWidth: 980, minHeight: 660).background(Theme.back).tint(accent)
    .preferredColorScheme(.dark)
    .alert(
      "Macru",
      isPresented: Binding(
        get: { ed.error != nil || (rec.error != nil && !rec.busy && !quiet()) },
        set: {
          if !$0 {
            ed.error = nil
            rec.error = nil
          }
        })
    ) {
      Button("OK") {}
    } message: {
      Text(ed.error ?? rec.error ?? "")
    }
    .dropDestination(for: URL.self) { urls, _ in
      guard let file = urls.first, file.isFileURL, !rec.busy, ed.progress == nil else {
        return false
      }
      ed.load(file)
      return true
    }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
    ) { _ in Task { await rec.prepareForSleep() } }
    .onAppear {
      if monitor == nil {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { key($0) }
      }
      if ed.project == nil, let i = CommandLine.arguments.firstIndex(of: "--movie"),
        i + 1 < CommandLine.arguments.count
      {
        ed.load(URL(fileURLWithPath: CommandLine.arguments[i + 1]))
      }
    }
  }
}
@MainActor final class Lifecycle: NSObject, NSApplicationDelegate {
  let recorder = Recorder()
  let editor = Editor()
  let library = Library()
  lazy var launcher = Launcher(recorder)
  lazy var setup = Setup()
  private var hud: Hud?
  private var watch: Any?
  private var wasBusy = false
  private var fromMain = false
  private var wantsMain = false
  /// SwiftUI provides this shortly after launch, so an early request waits for it.
  var openMain: (() -> Void)? {
    didSet {
      if wantsMain {
        wantsMain = false
        show()
      }
    }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    recorder.restore()
    hud = Hud(recorder)
    recorder.done = { [self] file, points in
      let sidecar = file.deletingPathExtension().appendingPathExtension("macru")
      if FileManager.default.fileExists(atPath: sidecar.path) {
        editor.load(sidecar)
      } else {
        editor.load(
          file, points: points, cursor: recorder.path, layers: recorder.recordedLayers,
          segmentStarts: recorder.segmentStarts)
      }
      show()
    }
    launcher.library = { [self] in show() }
    launcher.closed = { [self] in if fromMain { show() } }
    launcher.needsSetup = { [self] in setup.show(.screen) }
    setup.finished = { [self] in
      newRecording()
      if !UserDefaults.standard.bool(forKey: "tour.recorder") { launcher.beginTour() }
    }
    setup.allowedMic = { [self] in recorder.mic = true }
    watch = recorder.objectWillChange.sink { [weak self] _ in
      DispatchQueue.main.async { self?.follow() }
    }
    if !Setup.done || !CGPreflightScreenCaptureAccess() {
      setup.show(Setup.done ? .screen : nil)
    } else if editor.project == nil && !CommandLine.arguments.contains("--movie") {
      launcher.show()
    } else {
      show()
    }
    Hotkeys.shared.set(.record, true)
    Hotkeys.shared.handler = { [self] action in
      switch action {
      case .record:
        if recorder.busy {
          Task { await recorder.stop() }
        } else if editor.progress == nil {
          record()
        } else {
          show()
        }
      case .pause:
        Task {
          if recorder.phase == "Paused" {
            await recorder.record()
          } else {
            await recorder.stop(pause: true)
          }
        }
      case .draw: if recorder.phase == "Recording" { recorder.drawing.toggle() }
      case .clear: recorder.clearMarks()
      }
    }
  }
  private var mainWindow: NSWindow? {
    NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }
  }
  /// Shows the video library or the open edit.
  func show() {
    launcher.hide()
    fromMain = false
    if let w = mainWindow, w.isVisible || w.isMiniaturized {
      w.makeKeyAndOrderFront(nil)
    } else if let openMain {
      openMain()
    } else {
      wantsMain = true
    }
    NSApp.activate(ignoringOtherApps: true)
  }
  /// Swaps the library for the small recording widget.
  func newRecording() {
    guard !recorder.busy, editor.progress == nil else { return }
    guard CGPreflightScreenCaptureAccess() else {
      setup.show(.screen)
      return
    }
    editor.close()
    if let w = mainWindow, w.isVisible {
      fromMain = true
      w.orderOut(nil)
    }
    launcher.show()
  }
  /// Keeps one thing on screen: the widget before, the controls during, the editor after.
  private func follow() {
    if recorder.busy {
      if launcher.visible { launcher.hide() }
      wasBusy = true
    } else if wasBusy {
      wasBusy = false
      Task {
        try? await Task.sleep(for: .milliseconds(500))
        if !recorder.busy, editor.project == nil, mainWindow?.isVisible != true { launcher.show() }
      }
    }
  }
  /// Starts with the last choices.
  func record() {
    editor.close()
    launcher.quickStart()
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    if let url = urls.first, !recorder.busy, editor.progress == nil {
      editor.load(url)
      show()
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if recorder.busy { return false }
    if setup.visible || !CGPreflightScreenCaptureAccess() {
      setup.show(Setup.done ? .screen : nil)
    } else if mainWindow?.isVisible == true || mainWindow?.isMiniaturized == true {
      show()
    } else {
      launcher.show()
    }
    return false
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if recorder.busy || editor.progress != nil {
      let alert = NSAlert()
      alert.messageText = "Macru is still working"
      alert.informativeText = "Stop the recording or finish the export before quitting."
      alert.addButton(withTitle: "Return to Macru")
      alert.runModal()
      return .terminateCancel
    }
    recorder.persist()
    editor.flush()
    return .terminateNow
  }
}
struct MenuBar: View {
  @ObservedObject var rec: Recorder
  let life: Lifecycle
  var body: some View {
    if rec.busy {
      Text(rec.phase)
      if rec.phase == "Recording" {
        Button("Pause") { Task { await rec.stop(pause: true) } }
      }
      if rec.phase == "Paused" { Button("Resume") { Task { await rec.record() } } }
      Button("Stop recording") { Task { await rec.stop() } }
    } else {
      Button("New recording…") { life.newRecording() }
      Button("Record with last settings  \(Hotkeys.Action.record.label)") { life.record() }
      Divider()
      Button("Your videos") { life.show() }
      Button("Set up permissions…") { life.setup.show(.extras) }
      Divider()
      Button("Quit Macru") { NSApp.terminate(nil) }
    }
  }
}
struct MenuLabel: View {
  @ObservedObject var rec: Recorder
  let life: Lifecycle
  @Environment(\.openWindow) private var openWindow
  var body: some View {
    Image(systemName: rec.busy ? "stop.circle.fill" : "record.circle")
      .onAppear { life.openMain = { openWindow(id: "main") } }
    if rec.busy { ClockText(meter: rec.meter) }
  }
}
#if !MACRU_QA
  @main struct Macru: App {
    @NSApplicationDelegateAdaptor(Lifecycle.self) private var life
    var body: some Scene {
      Window("Macru", id: "main") {
        Workspace(
          rec: life.recorder, ed: life.editor, library: life.library,
          record: { life.newRecording() }, quiet: { life.launcher.visible })
      }.defaultSize(width: 1240, height: 820).windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(.suppressed).restorationBehavior(.disabled)
        .commands {
          CommandGroup(replacing: .newItem) {
            Button("New Recording") { life.newRecording() }.keyboardShortcut("n")
            Button("Open Video…") {
              life.show()
              life.editor.open()
            }.keyboardShortcut("o")
            Button("Your Videos") { life.show() }.keyboardShortcut("l")
          }
          CommandGroup(replacing: .help) {
            Button("Take the Tour") {
              if life.editor.project != nil {
                life.show()
                NotificationCenter.default.post(name: .tour, object: nil)
              } else {
                life.newRecording()
                if life.launcher.visible { life.launcher.beginTour() }
              }
            }
            Button("Set Up Permissions…") { life.setup.show(.welcome) }
          }
        }
      MenuBarExtra {
        MenuBar(rec: life.recorder, life: life)
      } label: {
        MenuLabel(rec: life.recorder, life: life)
      }
    }
  }
#endif
