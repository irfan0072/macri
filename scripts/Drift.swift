import AVFoundation
import AppKit
import ScreenCaptureKit

@main @MainActor struct Drift {
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
      let win = NSWindow(
        contentRect: NSRect(x: 50, y: 100, width: 360, height: 210), styleMask: .borderless,
        backing: .buffered, defer: false)
      win.backgroundColor = .black
      let label = NSTextField(labelWithString: "Macru sync")
      label.frame = NSRect(x: 10, y: 12, width: 330, height: 36)
      label.font = .monospacedSystemFont(ofSize: 18, weight: .semibold)
      label.textColor = .systemPurple
      win.contentView?.addSubview(label)
      win.orderFrontRegardless()
      do {
        try await Task.sleep(for: .milliseconds(400))
        let content = try await SCShareableContent.currentProcess
        guard let w = content.windows.first(where: { $0.windowID == win.windowNumber }) else {
          throw Problem("No fixture")
        }
        let r = Recorder()
        r.windows = [w]
        r.source = "w\(w.windowID)"
        r.delay = 0
        r.audio = true
        r.includeTestAudio = true
        r.clicks = false
        r.pointer = false
        r.directory = dir
        let player = try AVAudioPlayer(contentsOf: dir.appending(path: "signal.wav"))
        player.volume = 0.08
        player.prepareToPlay()
        var result: URL?
        r.done = { file, _ in result = file }
        await r.record()
        for _ in 0..<100 where r.phase == "Starting" {
          try await Task.sleep(for: .milliseconds(100))
        }
        guard r.phase == "Recording" else { throw Problem(r.error ?? r.phase) }
        guard player.play() else { throw Problem("Audio playback failed") }
        let start = CACurrentMediaTime()
        var last = false
        while CACurrentMediaTime() - start < 300 {
          let t = CACurrentMediaTime() - start
          let flash = t.truncatingRemainder(dividingBy: 30)
          let light = (1.0..<1.3).contains(flash) || (298.0..<298.3).contains(t)
          if light != last {
            win.backgroundColor = light ? .white : .black
            last = light
          }
          label.stringValue = "Macru sync · " + clockText(t)
          try await Task.sleep(for: .milliseconds(10))
          guard r.phase == "Recording" else { throw Problem(r.error ?? r.phase) }
        }
        await r.stop()
        for _ in 0..<180 where r.busy { try await Task.sleep(for: .milliseconds(100)) }
        guard let result else { throw Problem(r.error ?? "No movie") }
        print(result.path)
        exit(0)
      } catch {
        print(error.localizedDescription)
        exit(1)
      }
    }
    app.run()
  }
}
