import AVFoundation
import ImageIO

@main struct Smoke {
  static func main() async throws {
    var p = Project(
      path: CommandLine.arguments[1], clips: [Span(start: 0, end: 1), Span(start: 2, end: 3)],
      points: [Focus(t: 2.1, x: 0.6, y: 0.5)])
    p.speed = 1.25
    p.ratio = 2
    p.title = "Macri"
    p.cover = true
    precondition(p.slice(0.4, 1.2) == [Span(start: 0.5, end: 1), Span(start: 2, end: 2.5)])
    precondition(abs(p.markers[0].t - 0.88) < 0.001)
    let json = try JSONEncoder().encode(p)
    let decoded = try JSONDecoder().decode(Project.self, from: json)
    precondition(p == decoded)
    let render = try Render(p)
    let job = try render.exporter(false)
    let out = URL(fileURLWithPath: CommandLine.arguments[2])
    try await job.export(to: out, as: .mp4)
    let result = AVURLAsset(url: out)
    print(result.duration.seconds, result.tracks(withMediaType: .video).first!.naturalSize)
    precondition(abs(result.duration.seconds - 1.6) < 0.1)
    precondition(result.tracks(withMediaType: .audio).count == 1)
    precondition(
      result.tracks(withMediaType: .video).first!.naturalSize == CGSize(width: 360, height: 640))

    let source = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : p.path
    let duration = AVURLAsset(url: URL(fileURLWithPath: source)).duration.seconds
    var composite = Project(
      path: source, clips: [Span(start: 0, end: duration)], points: [Focus(t: 1, x: 0.4, y: 0.5)])
    composite.layers = [
      Layer(path: p.path, video: true, start: 0.3), Layer(path: p.path, video: false, gain: 0.35),
    ]
    composite.captions = [Caption(text: "Macri · Layer test", start: 0.1, end: 2.8)]
    composite.cursor = [Focus(t: 0, x: 0.1, y: 0.1), Focus(t: 1, x: 0.4, y: 0.5)]
    precondition(composite.srt.contains("00:00:00,100 --> 00:00:02,800"))
    let dir = out.deletingLastPathComponent()
    let rotated = dir.appending(path: "rotate.mp4")
    let vertical = try Render(Project(path: rotated.path, clips: [Span(start: 0, end: 2)]))
    precondition(vertical.video.renderSize == CGSize(width: 360, height: 640))
    let destination = dir.appending(path: "portrait.mp4")
    try await vertical.exporter(false).export(to: destination, as: .mp4)
    precondition(AVURLAsset(url: destination).tracks(withMediaType: .audio).isEmpty)
    do {
      _ = try await Transcriber().run(rotated, locale: "en-US") { _ in }
      preconditionFailure("Missing audio was accepted")
    } catch let error as Problem {
      precondition(error.errorDescription?.contains("no audio") == true)
    }
    var broken = p
    broken.clips = [Span(start: 2, end: 1)]
    precondition((try? Render(broken)) == nil)
    broken = p
    broken.layers = [Layer(path: dir.appending(path: "missing.mov").path, video: true)]
    precondition((try? Render(broken)) == nil)
    var original = p
    original.captions = [Caption(text: "A", start: 0.6, end: 2.8)]
    precondition(original.timelineCaptions.count == 2)
    precondition(abs(original.timelineCaptions[1].start - 0.8) < 0.001)
    print("PASS rotated silent video, missing audio, bad clip, missing layer, retimed cues")
    let gif = dir.appending(path: "selection.gif")
    try await render.gif(to: gif, range: Span(start: 0, end: 1)) { _ in }
    precondition(CGImageSourceGetCount(CGImageSourceCreateWithURL(gif as CFURL, nil)!) == 10)
    for hevc in [false, true] {
      let dest = dir.appending(path: hevc ? "hevc.mp4" : "layers.mp4")
      let start = Date()
      let render = try Render(composite)
      let job = try render.exporter(hevc)
      try await job.export(to: dest, as: .mp4)
      let file = AVURLAsset(url: dest)
      print(
        dest.lastPathComponent, file.duration.seconds, "export time",
        Date().timeIntervalSince(start))
      precondition(abs(file.duration.seconds - duration) < 0.15)
      precondition(!file.tracks(withMediaType: .audio).isEmpty)
    }
  }
}
