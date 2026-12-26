import AVFoundation
import AppKit
import ScreenCaptureKit
import SwiftUI

/// Renders real screens in an offscreen window. No screen recording permission is needed.
@main struct Shots {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      let dir = URL(fileURLWithPath: CommandLine.arguments[1])
      let movie = URL(fileURLWithPath: CommandLine.arguments[2])
      // With a third argument the script makes the pictures for the website and README.
      let site = CommandLine.arguments.count > 3
      app.applicationIconImage = NSImage(contentsOf: URL(fileURLWithPath: "assets/icon.svg"))
      @MainActor func shot<V: View>(_ name: String, _ size: CGSize, _ view: V, wait: Double = 1) async {
        let win = NSWindow(
          contentRect: CGRect(origin: CGPoint(x: -4000, y: 100), size: size), styleMask: [.titled],
          backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: .darkAqua)
        win.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        win.contentView = host
        win.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(wait))
        host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])!.write(
          to: dir.appending(path: name + ".png"))
        win.orderOut(nil)
      }
      /// Photographs real glass on screen, over a colorful backdrop, for about a second.
      @MainActor func live<V: View>(_ name: String, _ size: CGSize, _ view: V, wait: Double = 0.9) async {
        let screen = NSScreen.screens[0].frame
        let frame = CGRect(
          x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width,
          height: size.height)
        let win = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.level = .floating
        win.appearance = NSAppearance(named: .darkAqua)
        win.contentView = NSHostingView(
          rootView: ZStack {
            LinearGradient(
              colors: [.orange, .teal, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
            if !site {
              Text("Some document text behind the glass\nMore text to check that labels stay readable")
              .font(.system(size: 34)).foregroundStyle(.white).frame(maxHeight: .infinity, alignment: .bottom)
            }
            view.frame(width: size.width, height: size.height)
          })
        win.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(wait))
        do {
          // A process may always capture its own windows.
          let content = try await SCShareableContent.currentProcess
          let own = content.windows.first { $0.windowID == CGWindowID(win.windowNumber) }!
          let c = SCStreamConfiguration()
          c.width = Int(size.width * 2)
          c.height = Int(size.height * 2)
          c.showsCursor = false
          let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: own), configuration: c)
          try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(
            to: dir.appending(path: name + ".png"))
        } catch { print("FAIL", name, error) }
        win.orderOut(nil)
      }
      UserDefaults.standard.register(defaults: ["tour.editor": true, "tour.bar": true])
      let rec = Recorder()
      let ed = Editor()
      let store = dir.appending(path: "library")
      let names = ["Product demo", "Bug report", site ? "Release notes" : "নতুন ফিচার", "Onboarding walkthrough"]
        + (site ? ["Weekly update", "Settings tour", "Checkout flow", "Welcome video"] : [])
      for (i, n) in names.enumerated() {
        var p = Project(path: movie.path, clips: [Span(start: 0, end: 8 - Double(i) * 0.8)])
        p.name = n
        try! Editor.write(p, to: store.appending(path: "\(i).macri"))
      }
      let lib = Library(folders: [store])
      let size = CGSize(width: 1240, height: 820)
      if site {
        let face = CommandLine.arguments[3]
        ed.load(store.appending(path: "0.macri"))
        ed.edit { p in
          p.points = [Focus(t: 2, x: 0.75, y: 0.3), Focus(t: 5.4, x: 0.4, y: 0.7)]
          p.zooms = autoZooms(p.points)
          p.captions = [
            Caption(text: "Open the report", start: 0.6, end: 2.6),
            Caption(text: "and share it with your team", start: 3, end: 5.4),
          ]
          p.layers = [
            Layer(path: face, video: true, length: 8), Layer(path: movie.path, video: false, length: 8),
          ]
          p.marks = [
            Mark(
              kind: .arrow, points: [Focus(t: 0, x: 0.5, y: 0.44), Focus(t: 0, x: 0.735, y: 0.2)],
              start: 0, end: 3)
          ]
        }
        await live("editor", size, Workspace(rec: rec, ed: ed, library: lib), wait: 2.5)
        ed.close()
        await live("library", size, Workspace(rec: rec, ed: ed, library: lib), wait: 1.5)
        rec.mic = true
        rec.webcam = true
        let model = Launcher(rec)
        model.target = .screen
        await live("recorder", Launcher.size, LauncherView(model: model, rec: rec))
        let setup = Setup()
        setup.step = .screen
        await live("setup", CGSize(width: 620, height: 560), SetupView(setup: setup))
        rec.phase = "Recording"
        rec.elapsed = 83
        rec.drawing = true
        await live("draw", CGSize(width: 860, height: 180), ControlBar(rec: rec, pen: Pen()))
        exit(0)
      }
      await shot("home", size, Workspace(rec: rec, ed: ed, library: lib), wait: 2.5)
      ed.load(store.appending(path: "0.macri"))
      ed.edit { p in
        p.points = [Focus(t: 1, x: 0.3, y: 0.3), Focus(t: 2, x: 0.8, y: 0.7)]
        p.zooms = autoZooms(p.points)
        p.clips = [Span(start: 0, end: 4), Span(start: 5, end: 8, rate: 2)]
        p.captions = [Caption(text: "Hello there", start: 0.5, end: 2.5), Caption(text: "স্বাগতম", start: 3, end: 5.6)]
        p.layers = [Layer(path: movie.path, video: true, length: 5), Layer(path: movie.path, video: true, start: 5, length: 3), Layer(path: movie.path, video: false, length: 5), Layer(path: movie.path, video: false, start: 5, length: 3), Layer(path: movie.path, video: false, length: 6, name: "Music")]
        p.marks = [
          Mark(kind: .arrow, points: [Focus(t: 0, x: 0.2, y: 0.6), Focus(t: 0, x: 0.5, y: 0.35)], start: 0.4, end: 3),
          Mark(kind: .text, points: [Focus(t: 0, x: 0.55, y: 0.2)], start: 0.2, end: 6, text: "Click here"),
        ]
      }
      ed.selection = .clip(1)
      for panel in Panel.allCases {
        ed.panel = panel
        if panel == .zoom { ed.selection = .zoom(ed.project!.zooms![0].id) }
        if panel == .draw { ed.selection = .mark(ed.project!.marks![1].id) }
        if panel == .style {
          await live("editor-live", size, Workspace(rec: rec, ed: ed, library: lib), wait: 2)
          UserDefaults.standard.register(defaults: ["tour.editor": false])
          await live("editor-tour", size, Workspace(rec: rec, ed: ed, library: lib), wait: 2.2)
          UserDefaults.standard.register(defaults: ["tour.editor": true])
        }
        await shot("editor-\(panel)", size, Workspace(rec: rec, ed: ed, library: lib), wait: panel == .style ? 2.5 : 1)
      }
      await shot("export", CGSize(width: 430, height: 390), ExportSheet(ed: ed, p: ed.project!))
      await shot("options", CGSize(width: 330, height: 316), RecordingOptions(rec: rec))
      await shot("crop", CGSize(width: 690, height: 540), CropSheet(ed: ed), wait: 1.5)
      ed.close()
      await live("library", size, Workspace(rec: rec, ed: ed, library: lib), wait: 1.5)
      await live("library-empty", size, Workspace(rec: rec, ed: ed, library: Library(folders: [])))
      let model = Launcher(rec)
      rec.mic = true
      await live("widget", Launcher.size, LauncherView(model: model, rec: rec))
      model.tray = .options
      await live("widget-options", Launcher.size, LauncherView(model: model, rec: rec))
      model.tray = .source
      model.target = .window
      await live("widget-window", Launcher.size, LauncherView(model: model, rec: rec))
      model.tray = nil
      model.tour = 1
      await live("widget-tour", Launcher.size, LauncherView(model: model, rec: rec))
      let setup = Setup()
      for step in Setup.Step.allCases {
        setup.step = step
        await live("setup-\(step)", CGSize(width: 620, height: 560), SetupView(setup: setup))
      }
      rec.phase = "Recording"
      rec.elapsed = 83
      rec.drawing = true
      await live("bar", CGSize(width: 860, height: 180), ControlBar(rec: rec, pen: Pen()))
      rec.phase = "Ready"
      ed.close()
      exit(0)
    }
    app.run()
  }
}
