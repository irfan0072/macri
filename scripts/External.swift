import AVFoundation
import AppKit
import ScreenCaptureKit

@main @MainActor struct External {
  static let root = Bundle.main.bundleURL.deletingLastPathComponent()
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    Task { @MainActor in
      do {
        let id = try String(contentsOf: root.appending(path: "fixture"), encoding: .utf8).split(
          separator: " ")
        guard id.count == 2, let pid = Int32(id[0]), let wid = UInt32(id[1]) else {
          throw Problem("Fixture missing")
        }
        let r = Recorder()
        await r.reload()
        guard
          let w = r.windows.first(where: {
            $0.windowID == wid && $0.owningApplication?.processID == pid
              && $0.title == "Macri disposable test pattern"
          })
        else {
          throw Problem(r.error ?? "Fixture not in source picker")
        }
        r.source = "w\(w.windowID)"
        r.audio = false
        r.mic = false
        r.pointer = false
        r.clicks = false
        r.delay = 0
        r.directory = root
        var result: URL?
        r.done = { url, _ in result = url }
        await r.record()
        for _ in 0..<80 where r.phase == "Starting" {
          try await Task.sleep(for: .milliseconds(100))
        }
        guard r.phase == "Recording" else { throw Problem(r.error ?? r.phase) }
        try await Task.sleep(for: .seconds(4))
        await r.stop()
        for _ in 0..<100 where r.busy { try await Task.sleep(for: .milliseconds(100)) }
        guard let url = result else { throw Problem(r.error ?? r.phase) }
        let asset = AVURLAsset(url: url)
        let frame = try await AVAssetImageGenerator(asset: asset).image(at: stamp(1)).image
        let duration = try await asset.load(.duration).seconds
        try "PASS external test window \(frame.width)x\(frame.height) duration \(duration)".write(
          to: root.appending(path: "report"), atomically: true, encoding: .utf8)
      } catch {
        try? error.localizedDescription.write(
          to: root.appending(path: "report"), atomically: true, encoding: .utf8)
      }
      exit(0)
    }
    app.run()
  }
}
