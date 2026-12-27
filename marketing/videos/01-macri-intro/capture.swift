import AVFoundation
import AppKit
import ScreenCaptureKit
import SwiftUI

/// Photographs real Macri screens for the intro video. Arguments: folder, movie, face movie, voice, screen picture, icon.
@main struct Capture {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      let a = CommandLine.arguments
      let dir = URL(fileURLWithPath: a[1])
      let movie = a[2], face = a[3], voice = a[4], logo = a[6]
      let desk = NSImage(contentsOfFile: a[5])!
      app.applicationIconImage = NSImage(contentsOf: URL(fileURLWithPath: "assets/icon.svg"))
      UserDefaults.standard.register(defaults: ["tour.editor": true, "tour.bar": true])
      let full = CGSize(width: 1440, height: 810)
      @MainActor func live<V: View>(_ name: String, _ size: CGSize, _ view: V, wait: Double = 0.7, desktop: Bool = false) async {
        let screen = NSScreen.screens[0].frame
        let win = NSWindow(
          contentRect: CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height),
          styleMask: .borderless, backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.level = .floating
        win.appearance = NSAppearance(named: .darkAqua)
        win.contentView = NSHostingView(
          rootView: ZStack(alignment: .bottom) {
            if desktop {
              Image(nsImage: desk).resizable().frame(width: size.width, height: size.height)
            } else {
              LinearGradient(colors: [Color(red: 0.24, green: 0.18, blue: 0.62), Color(red: 0.55, green: 0.24, blue: 0.42)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            view
          }.frame(width: size.width, height: size.height))
        win.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(wait))
        do {
          let content = try await SCShareableContent.currentProcess
          let own = content.windows.first { $0.windowID == CGWindowID(win.windowNumber) }!
          let c = SCStreamConfiguration()
          c.width = Int(size.width * 2)
          c.height = Int(size.height * 2)
          c.showsCursor = false
          let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: own), configuration: c)
          try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: dir.appending(path: name + ".png"))
        } catch { print("FAIL", name, error) }
        win.orderOut(nil)
      }
      func still(_ name: String, _ p: Project, _ t: Double) async throws {
        let r = try Render(p, limit: 1920)
        let g = AVAssetImageGenerator(asset: r.asset)
        g.videoComposition = r.video
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        let image = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: dir.appending(path: name + ".png"))
      }

      let rec = Recorder()
      let model = Launcher(rec)
      @MainActor func bar(_ name: String) async { await live(name, full, LauncherView(model: model, rec: rec).frame(width: Launcher.size.width, height: Launcher.size.height), desktop: true) }
      rec.audio = false
      model.target = .screen; await bar("bar-screen")
      model.target = .window; model.tray = nil; await bar("bar-window")
      model.target = .area; model.tray = nil; await bar("bar-area")
      model.target = .screen; model.tray = nil
      rec.mic = true; await bar("bar-mic")
      rec.audio = true; await bar("bar-sound")
      rec.webcam = true; await bar("bar-camera")
      @MainActor func hud(_ name: String) async { await live(name, CGSize(width: 860, height: 180), ControlBar(rec: rec, pen: Pen()).background(Color(red: 0.13, green: 0.1, blue: 0.24))) }
      rec.phase = "Recording"; rec.elapsed = 12; await hud("hud-recording")
      rec.phase = "Paused"; await hud("hud-paused")
      rec.phase = "Recording"; rec.elapsed = 24; rec.drawing = true; await hud("hud-drawing")
      rec.drawing = false
      rec.phase = "Ready"

      let store = dir.appending(path: "library")
      let names = ["Product demo", "Bug report", "Release notes", "Onboarding walkthrough", "Weekly update", "Settings tour", "Checkout flow", "Welcome video"]
      for (i, n) in names.enumerated() {
        var p = Project(path: movie, clips: [Span(start: 0, end: 12 - Double(i))])
        p.name = n
        try! Editor.write(p, to: store.appending(path: "\(i).macri"))
      }
      let lib = Library(folders: [store])
      let ed = Editor()
      ed.load(store.appending(path: "0.macri"))
      @MainActor func editor(_ name: String, _ panel: Panel, wait: Double = 1) async {
        ed.panel = panel
        await live(name, full, Workspace(rec: rec, ed: ed, library: lib), wait: wait)
      }
      @MainActor func edit(_ change: @escaping (inout Project) -> Void) { ed.edit { change(&$0) } }
      let mic = Layer(path: voice, video: false, length: 12, name: "Microphone")
      edit { $0.layers = [Layer(path: face, video: true, length: 12, size: 0.24), mic] }
      await editor("ed-plain", .style, wait: 3)
      edit {
        $0.points = [Focus(t: 2, x: 0.9, y: 0.092), Focus(t: 6.5, x: 0.694, y: 0.6)]
        $0.zooms = autoZooms($0.points)
      }
      ed.selection = .zoom(ed.project!.zooms![0].id)
      await editor("ed-zoom", .zoom)
      edit { $0.zooms![0].start = 2.6; $0.zooms![0].end = 5.6 }
      await editor("ed-zoom-long", .zoom)
      edit { $0.zooms![0].follow = true }
      await editor("ed-zoom-follow", .zoom)
      ed.selection = nil
      let zooms = ed.project!.zooms!
      edit { $0.zooms = []; $0.points = []; $0.layers = [Layer(path: face, video: true, length: 12, size: 0.24)] }
      edit { $0.clips = [Span(start: 0, end: 4), Span(start: 4, end: 8), Span(start: 8, end: 12)] }
      ed.selection = .clip(1)
      await editor("ed-split", .adjust)
      edit { $0.clips = [Span(start: 0, end: 4), Span(start: 4.8, end: 7.2), Span(start: 8, end: 12)] }
      await editor("ed-trim", .adjust)
      edit { $0.clips = [Span(start: 4.8, end: 7.2), Span(start: 0, end: 4), Span(start: 8, end: 12)] }
      ed.selection = .clip(0)
      await editor("ed-move", .adjust)
      edit { $0.clips[2].rate = 2 }
      ed.selection = .clip(2)
      await editor("ed-speed", .adjust)
      ed.selection = nil
      edit { $0.clips = [Span(start: 0, end: 12)]; $0.layers = [Layer(path: face, video: true, length: 12, size: 0.24), mic]; $0.zooms = zooms }
      edit { $0.captions = [
        Caption(text: "Here is our weekly report", start: 0.3, end: 2.6), Caption(text: "Friday was our best day", start: 3, end: 5.6),
        Caption(text: "Now share it with the team", start: 6.2, end: 9.2)] }
      ed.seek(4)
      await editor("ed-captions", .captions, wait: 1.6)
      edit { $0.layers!.append(Layer(path: voice, video: false, length: 12, gain: 0.3, fade: 1.5, name: "Music")) }
      ed.selection = .layer(ed.project!.layers!.last!.id)
      await editor("ed-music", .audio, wait: 1.6)
      edit { $0.keys = [KeyPress(t: 3.6, text: "⌘C"), KeyPress(t: 3.9, text: "⌘V")]; $0.showKeys = true; $0.captions = [] }
      ed.selection = nil
      ed.seek(4.2)
      await editor("ed-keys", .adjust, wait: 1.6)
      edit { $0.keys = []; $0.zooms = [] ; $0.marks = [Mark(kind: .arrow, points: [Focus(t: 0, x: 0.46, y: 0.42), Focus(t: 0, x: 0.62, y: 0.5)], start: 0, end: 8, width: 0.012)] }
      ed.selection = .mark(ed.project!.marks![0].id)
      ed.seek(1)
      await editor("ed-mark", .draw, wait: 1.6)
      edit { $0.marks![0].points = [Focus(t: 0, x: 0.72, y: 0.3), Focus(t: 0, x: 0.86, y: 0.13)]; $0.marks![0].color = 0xffb020 }
      await editor("ed-mark-moved", .draw, wait: 1.6)
      ed.selection = nil
      edit { $0.marks = []; $0.zooms = zooms }
      ed.options.limit = 3840
      await live("export-mp4", CGSize(width: 430, height: 390), ExportSheet(ed: ed, p: ed.project!).background(Color(white: 0.13)))
      ed.options.gif = true
      await live("export-gif", CGSize(width: 430, height: 390), ExportSheet(ed: ed, p: ed.project!).background(Color(white: 0.13)))
      ed.options.gif = false
      ed.close()
      await live("library", full, Workspace(rec: rec, ed: ed, library: lib), wait: 1.6)
      let setup = Setup()
      setup.step = .screen
      await live("setup", CGSize(width: 620, height: 560), SetupView(setup: setup))

      // Finished pictures from the export renderer.
      let cam = Layer(path: face, video: true, length: 12, size: 0.26)
      var p = Project(path: movie, clips: [Span(start: 0, end: 12)])
      p.padding = 0; p.radius = 0; p.shadow = 0
      do {
        try await still("look-0", p, 1)
        p.padding = 0.07; p.background = 0; try await still("look-1", p, 1)
        p.radius = 0.04; try await still("look-2", p, 1)
        p.shadow = 1; try await still("look-3", p, 1)
        p.crop = Crop(x: 0.177, y: 0, w: 0.823, h: 1); p.background = 6; p.ratio = 1; try await still("look-4", p, 1)
        p.logo = Logo(path: logo, x: 0.03, y: 0.04, size: 0.09, opacity: 1); try await still("look-5", p, 1)
        var c = cam; p.layers = [c]; try await still("cam-1", p, 1)
        c.x = 0.05; p.layers = [c]; try await still("cam-2", p, 1)
        c.x = 0.95; c.y = 0.07; c.size = 0.34; p.logo = nil; p.layers = [c]; try await still("cam-3", p, 1)
      } catch { print("FAIL still", error) }
      print("PASS capture")
      exit(0)
    }
    app.run()
  }
}
