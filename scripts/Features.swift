import AVFoundation
import AppKit
import CoreImage

// Checks behavior by decoding rendered pixels and samples, not by trusting settings.
var failures = 0
func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
  print(ok ? "PASS" : "FAIL", name, ok ? "" : detail())
  if !ok { failures += 1 }
}
func near(_ a: Double, _ b: Double, _ e: Double = 0.001) -> Bool { abs(a - b) <= e }

struct Pixels {
  let image: CGImage
  let data: [UInt8]
  init(_ image: CGImage) {
    self.image = image
    var d = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let c = CGContext(
      data: &d, width: image.width, height: image.height, bitsPerComponent: 8,
      bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    data = d
  }
  /// Fractions from the top left.
  func at(_ x: Double, _ y: Double) -> [Int] {
    let px = min(image.width - 1, max(0, Int(x * Double(image.width))))
    let py = min(image.height - 1, max(0, Int(y * Double(image.height))))
    let i = (py * image.width + px) * 4
    return data[i..<(i + 3)].map(Int.init)
  }
}
func frame(_ p: Project, _ t: Double) async throws -> Pixels {
  let r = try Render(p, limit: 1280)
  let g = AVAssetImageGenerator(asset: r.asset)
  g.videoComposition = r.video
  g.requestedTimeToleranceBefore = .zero
  g.requestedTimeToleranceAfter = .zero
  return Pixels(try await g.image(at: stamp(t)).image)
}
func close(_ a: [Int], _ b: [Int], _ e: Int = 22) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= e } }

@main struct Features {
  @MainActor static func main() async throws {
    let dir = URL(fileURLWithPath: CommandLine.arguments[1])
    let part = CommandLine.arguments[2]
    let flat = dir.appending(path: "flat.mp4").path
    let quad = dir.appending(path: "quad.mp4").path
    func plain(_ path: String, _ end: Double = 6) -> Project {
      var p = Project(path: path, clips: [Span(start: 0, end: end)])
      p.padding = 0
      p.radius = 0
      p.shadow = 0
      p.background = 5
      p.highlight = false
      p.zooms = []
      return p
    }
    switch part {
    case "model": try await model(flat)
    case "render": try await render(plain(flat), plain(quad), dir)
    case "audio": try await audio(plain, dir)
    case "editor": try await editor(flat, dir)
    default: fatalError()
    }
    print(failures == 0 ? "PASS all \(part)" : "FAIL \(failures) in \(part)")
    exit(failures == 0 ? 0 : 1)
  }

  static func model(_ path: String) async throws {
    var p = Project(path: path, clips: [Span(start: 0, end: 2), Span(start: 3, end: 5, rate: 2)])
    check(near(p.duration, 3), "clip speed shortens the edit")
    check(near(p.original(2.5), 4), "edited time maps into a fast clip")
    p.speed = 2
    check(near(p.duration, 1.5) && near(p.original(1.25), 4), "project and clip speed combine")
    let s = p.placed(1, 4)
    check(
      s.count == 2 && near(s[0].start, 0.5) && near(s[0].end, 1) && near(s[1].end, 1.25),
      "ranges follow cuts and speeds", "\(s)")
    // Mapping must round trip everywhere.
    var worst = 0.0
    for i in 0..<300 {
      let t = Double(i) / 300 * p.duration
      let raw = p.original(t)
      let back = p.placed(raw, raw + 0.0001).map(\.start).min { abs($0 - t) < abs($1 - t) } ?? 99
      worst = max(worst, abs(back - t))
    }
    check(worst < 0.001, "time mapping round trips", "\(worst)")
    let halves = p.slice(0, 0.7) + p.slice(0.7, p.duration)
    check(
      near(halves.reduce(0) { $0 + $1.played }, 3, 0.0001) && halves.last?.rate == 2,
      "splitting keeps length and speed")
    let cut = p.removing([Span(start: 1, end: 1.5), Span(start: 3.5, end: 9)])
    check(
      cut == [
        Span(start: 0, end: 1), Span(start: 1.5, end: 2), Span(start: 3, end: 3.5, rate: 2),
      ], "removing ranges", "\(cut)")

    let old = """
      {"path":"/a.mp4","clips":[{"start":0,"end":2}],"points":[],"zoom":1.65,"speed":1,"volume":1,"padding":0.05,"radius":0.02,"background":0,"ratio":0,"brightness":0,"saturation":1,"contrast":1,"title":"","titleSeconds":4,"highlight":true,"cover":false,"left":0.2,"top":0.2,"width":0.3,"height":0.1}
      """
    check(
      (try? JSONDecoder().decode(Project.self, from: Data(old.utf8))) != nil,
      "0.4 project files still open")

    let z = autoZooms([
      Focus(t: 1, x: 0.2, y: 0.2), Focus(t: 1.8, x: 0.25, y: 0.2), Focus(t: 3, x: 0.9, y: 0.8),
      Focus(t: 20, x: 0.5, y: 0.5),
    ])
    check(z.count == 3, "clicks group into zoom blocks", "\(z)")
    check(zip(z, z.dropFirst()).allSatisfy { $0.end <= $1.start + 0.0001 }, "zooms never overlap")
    var random = SystemRandomNumberGenerator()
    var clean = true
    for _ in 0..<400 {
      let clicks = (0..<Int.random(in: 0...30, using: &random)).map { _ in
        Focus(t: .random(in: 0...60), x: .random(in: 0...1), y: .random(in: 0...1))
      }
      let z = autoZooms(clicks, limit: 60)
      if !zip(z, z.dropFirst()).allSatisfy({ $0.end <= $1.start + 1e-9 })
        || !z.allSatisfy({ $0.end > $0.start && $0.start >= 0 && $0.end <= 60 })
      {
        clean = false
      }
    }
    check(clean, "400 random click sets give valid zooms")

    // No visible jump between neighboring frames.
    let path = ZoomPath(z, level: 2, cursor: [])
    var jump = 0.0
    var lo = 9.0
    var stage = Stage(size: CGSize(width: 1600, height: 900))
    stage.box = CGRect(x: 0, y: 0, width: 1600, height: 900)
    for i in 0..<1500 {
      let a = path.at(Double(i) / 60)
      let b = path.at(Double(i + 1) / 60)
      let u = stage.canvas(CGPoint(x: 0.5, y: 0.5), a)
      let v = stage.canvas(CGPoint(x: 0.5, y: 0.5), b)
      jump = max(jump, hypot(u.x - v.x, u.y - v.y), abs(a.z - b.z))
      lo = min(lo, a.z)
    }
    check(jump < 0.09 && lo >= 0.999, "zoom motion is continuous", "\(jump) \(lo)")
    stage.crop = Crop(x: 0.2, y: 0.1, w: 0.5, h: 0.6)
    stage.box = CGRect(x: 100, y: 60, width: 1400, height: 780)
    var error = 0.0
    for c in [Camera(), Camera(z: 2.3, x: 0.6, y: 0.3), Camera(z: 4, x: 0, y: 1)] {
      let a = CGPoint(x: 0.33, y: 0.44)
      let b = stage.canvas(stage.source(a, c), c)
      error = max(error, hypot(a.x - b.x, a.y - b.y))
    }
    check(error < 1e-9, "preview coordinates round trip with crop and zoom")

    check(
      !Mark(kind: .pen, points: [], start: 0, end: 1).valid
        && !Mark(kind: .box, points: [Focus(t: 0, x: .nan, y: 0), Focus(t: 0, x: 1, y: 1)], start: 0, end: 1).valid
        && !Mark(kind: .arrow, points: [Focus(t: 0, x: 0, y: 0)], start: 0, end: 1).valid,
      "broken drawings are rejected")
    check(chord([], code: 0, characters: "a") == nil, "plain typing is never recorded")
    check(chord([.shift], code: 0, characters: "A") == nil, "shifted typing is never recorded")
    check(chord([.option], code: 0, characters: "å") == nil, "option characters are never recorded")
    check(chord([.command, .shift], code: 35, characters: "p") == "⇧ ⌘ P", "shortcuts are formatted")
    check(
      [15, 35, 2, 7].allSatisfy { chord([.control, .option], code: $0, characters: "r") == nil }
        && chord([.control, .option], code: 0, characters: "a") == "⌃ ⌥ A"
        && chord([.command, .option], code: 2, characters: "d") == "⌥ ⌘ D",
      "Macru's own shortcuts stay out of the video")
    let room = CGSize(width: 980, height: 660)
    let card = CGSize(width: 340, height: 170)
    let holes = [
      CGRect(x: 10, y: 50, width: 640, height: 340), CGRect(x: 910, y: 50, width: 64, height: 340),
      CGRect(x: 10, y: 400, width: 960, height: 250), CGRect(x: 880, y: 5, width: 90, height: 34),
      CGRect.zero,
    ]
    check(
      holes.allSatisfy {
        let c = TourOverlay.place($0, card: card, in: room)
        return CGRect(origin: .zero, size: room).contains(
          CGRect(x: c.x - 170, y: c.y - 85, width: 340, height: 170))
      }, "tour cards stay inside the smallest window")
    var tall = Project(path: "/x", clips: [Span(start: 0, end: 9)])
    let short = Timeline.height(tall)
    tall.captions = [Caption(text: "a", start: 0, end: 1)]
    tall.layers = [part(false, 0, 5), part(true, 0, 5), part(false, 0, 5)]
    check(short == 224 && Timeline.height(tall) == 276, "timeline grows with its rows", "\(short) \(Timeline.height(tall))")
    await MainActor.run {
      let rec = Recorder()
      let model = Launcher(rec)
      model.target = .screen
      check(!model.ready && model.title(.window) == "Window", "widget waits for a source")
      model.toggle(.options)
      let opened = model.tray == .options
      model.toggle(.options)
      check(opened && model.tray == nil, "widget options open and close")
      model.beginTour()
      let began = model.tour == 0
      model.endTour()
      check(began && model.tour == nil && UserDefaults.standard.bool(forKey: "tour.recorder"), "widget tour is shown once")
      let setup = Setup()
      setup.step = .extras
      check(Setup().step == .extras, "setup continues after macOS reopens the app")
      var done = false
      setup.finished = { done = true }
      setup.next()
      setup.next()
      check(done && Setup.done && Setup().step == .welcome, "setup finishes")
      for k in ["setup.done", "setup.step", "tour.recorder", "target"] { UserDefaults.standard.removeObject(forKey: k) }
    }
    func part(_ video: Bool, _ start: Double, _ length: Double) -> Layer {
      Layer(path: "/x", video: video, start: start, length: length)
    }
    check(
      layerRows([part(false, 0, 5), part(true, 0, 5), part(false, 5, 3), part(true, 5, 3)]) == [0, 1, 0, 1]
        && layerRows([part(false, 0, 5), part(false, 4, 3)]) == [0, 1],
      "resumed microphone and camera share their rows")
    let quiet = quietSpans(
      Array(repeating: Float(0.2), count: 50) + Array(repeating: 0.001, count: 100)
        + Array(repeating: 0.2, count: 50), window: 0.02)
    check(quiet.count == 1 && near(quiet[0].start, 1.18, 0.03) && near(quiet[0].end, 2.82, 0.03),
      "pause detection", "\(quiet)")
    check(quietSpans(Array(repeating: 0.2, count: 200), window: 0.02).isEmpty, "steady speech is kept")
    check(quietSpans(Array(repeating: 0, count: 200), window: 0.02).isEmpty, "silent file is not cut to nothing")
  }

  static func render(_ flat: Project, _ quad: Project, _ dir: URL) async throws {
    let base = try await frame(flat, 2).at(0.5, 0.5)
    func two(_ k: Mark.Kind, _ a: (Double, Double), _ b: (Double, Double)) -> Mark {
      Mark(
        kind: k, points: [Focus(t: 0, x: a.0, y: a.1), Focus(t: 0, x: b.0, y: b.1)], start: 1, end: 3,
        color: 0xff0000, width: 0.02)
    }
    var p = flat
    p.marks = [two(.box, (0.2, 0.2), (0.8, 0.8))]
    var f = try await frame(p, 2)
    check(close(f.at(0.2, 0.5), [255, 0, 0], 40), "rectangle edge is drawn in place", "\(f.at(0.2, 0.5))")
    check(close(f.at(0.5, 0.5), base), "rectangle is hollow")
    f = try await frame(p, 4)
    check(close(f.at(0.2, 0.5), base), "drawing ends on time")
    p.marks = [two(.arrow, (0.2, 0.8), (0.8, 0.2))]
    f = try await frame(p, 2)
    check(close(f.at(0.5, 0.5), [255, 0, 0], 40) && close(f.at(0.2, 0.2), base), "arrow direction")
    p.marks = [
      Mark(
        kind: .pen, points: (0...20).map { Focus(t: Double($0) / 20, x: 0.1 + Double($0) * 0.04, y: 0.5) },
        start: 1, end: 5, color: 0x00ff00, width: 0.03)
    ]
    f = try await frame(p, 1.4)
    let before = f.at(0.8, 0.5)
    let early = f.at(0.2, 0.5)
    f = try await frame(p, 3)
    check(
      close(before, base) && close(early, [0, 255, 0], 60) && close(f.at(0.8, 0.5), [0, 255, 0], 60),
      "pen strokes replay as drawn", "\(before) \(early)")
    p.marks = [Mark(kind: .text, points: [Focus(t: 0, x: 0.3, y: 0.3)], start: 1, end: 3, color: 0xffffff, width: 0.02, text: "বাংলা Text")]
    f = try await frame(p, 2)
    check(!close(f.at(0.305, 0.32), base), "Bangla text label is drawn")
    p.marks = [two(.spotlight, (0.1, 0.1), (0.3, 0.3)), two(.spotlight, (0.6, 0.6), (0.9, 0.9))]
    f = try await frame(p, 2)
    check(
      close(f.at(0.2, 0.2), base) && close(f.at(0.75, 0.75), base)
        && f.at(0.5, 0.5).reduce(0, +) < base.reduce(0, +) * 2 / 3,
      "two spotlights stay bright", "\(f.at(0.2, 0.2)) \(f.at(0.75, 0.75)) \(f.at(0.5, 0.5)) \(base)")

    // Blur must hide detail for its whole range, including the first and last frame.
    var b = quad
    b.path = dir.appending(path: "fine.mp4").path
    b.marks = [two(.blur, (0.3, 0.3), (0.7, 0.7))]
    func detail(_ q: Pixels, _ x: Double) -> Int {
      let row = (0..<60).map { q.at(x + Double($0) / 1280, 0.5)[1] }
      return zip(row, row.dropFirst()).map { abs($0 - $1) }.max()!
    }
    for t in [1.0, 2.0, 2.95] {
      f = try await frame(b, t)
      check(detail(f, 0.45) < 25 && detail(f, 0.1) > 90, "blur hides detail at \(t) s", "\(detail(f, 0.45)) \(detail(f, 0.1))")
    }

    // quad: red top left, green top right, blue bottom left, white bottom right.
    let q = try await frame(quad, 1)
    let red = q.at(0.25, 0.25)
    let blue = q.at(0.25, 0.75)
    var c = quad
    c.crop = Crop(x: 0, y: 0.5, w: 0.5, h: 0.5)
    f = try await frame(c, 1)
    check(close(f.at(0.1, 0.1), blue) && close(f.at(0.9, 0.9), blue), "crop keeps the chosen corner", "\(f.at(0.1, 0.1))")
    c.crop = nil
    c.zooms = [Zoom(start: 0, end: 5, x: 0.1, y: 0.1, scale: 3)]
    f = try await frame(c, 2.5)
    check(close(f.at(0.9, 0.9), red), "zoom centers on its target", "\(f.at(0.9, 0.9)) \(red)")
    f = try await frame(c, 5.5)
    check(close(f.at(0.25, 0.75), blue), "zoom returns to the full picture")
    c.cursor = (0...300).map { Focus(t: Double($0) / 50, x: $0 < 150 ? 0.1 : 0.1, y: $0 < 150 ? 0.1 : 0.9) }
    c.cursorScale = 0
    c.zooms = [Zoom(start: 0, end: 6, x: 0.9, y: 0.1, scale: 3, follow: true)]
    let first = try await frame(c, 1.5)
    f = try await frame(c, 4.8)
    check(close(first.at(0.5, 0.5), red) && close(f.at(0.5, 0.5), blue), "zoom follows the cursor", "\(first.at(0.5, 0.5)) \(f.at(0.5, 0.5))")

    // The camera path uses another compositor. Colors must match.
    var l = quad
    l.layers = [Layer(path: quad.path, video: true, x: 1, y: 1, size: 0.2)]
    f = try await frame(l, 1)
    check(close(f.at(0.25, 0.25), red, 6) && close(f.at(0.25, 0.75), blue, 6), "adding a camera keeps colors", "\(f.at(0.25, 0.25)) \(red)")
    l.layers![0].size = 0.5
    l.layers![0].round = false
    let normal = try await frame(l, 1)
    l.layers![0].mirror = true
    f = try await frame(l, 1)
    let left = normal.at(0.76, 0.6)
    check(!close(left, f.at(0.76, 0.6)) && close(left, f.at(0.97, 0.6), 30), "camera mirror", "\(left) \(f.at(0.76, 0.6)) \(f.at(0.97, 0.6))")

    // A dark blue square image also checks wallpaper orientation.
    let art = dir.appending(path: "wall.png")
    let cg = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    cg.setFillColor(red: 0, green: 0, blue: 0.5, alpha: 1)
    cg.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
    try NSBitmapImageRep(cgImage: cg.makeImage()!).representation(using: .png, properties: [:])!.write(to: art)
    var w = flat
    w.padding = 0.2
    w.wallpaper = art.path
    f = try await frame(w, 1)
    check(close(f.at(0.03, 0.5), [0, 0, 128], 16), "image background", "\(f.at(0.03, 0.5))")
    w.wallpaper = "/missing.png"
    check((try? Render(w)) == nil, "missing background is reported")
    w.wallpaper = nil
    w.colors = [0xff0000, 0xff0000]
    f = try await frame(w, 1)
    check(close(f.at(0.03, 0.5), [255, 0, 0], 16), "custom colors")
    var g = flat
    g.logo = Logo(path: art.path, x: 1, y: 0, size: 0.2, opacity: 1)
    f = try await frame(g, 1)
    check(close(f.at(0.97, 0.05), [0, 0, 128], 20) && close(f.at(0.03, 0.05), base), "logo position")
    var k = flat
    k.keys = [KeyPress(t: 1, text: "⌘ K")]
    f = try await frame(k, 1.5)
    let shown = (0..<100).contains { !close(f.at(0.4 + Double($0) / 500, 0.78), base, 30) }
    f = try await frame(k, 3)
    let gone = (0..<100).allSatisfy { close(f.at(0.4 + Double($0) / 500, 0.78), base, 30) }
    check(shown && gone, "shortcut badge appears then leaves", "\(shown) \(gone)")

    // Low frame rate screen recordings still render smooth motion.
    var slow = flat
    slow.path = dir.appending(path: "slow.mp4").path
    let r = try Render(slow)
    check(r.video.frameDuration.seconds < 0.034, "still screens render at 30 fps", "\(r.video.frameDuration.seconds)")
    var retimed = quad
    retimed.clips = [Span(start: 0, end: 2), Span(start: 2, end: 6, rate: 4)]
    let out = dir.appending(path: "retimed.mp4")
    try await Render(retimed, limit: 640, fps: 60).exporter(false).export(to: out, as: .mp4)
    let d = try await AVURLAsset(url: out).load(.duration).seconds
    let rate = try await AVURLAsset(url: out).loadTracks(withMediaType: .video)[0].load(.nominalFrameRate)
    check(near(d, 3, 0.08) && rate > 55, "retimed 60 fps export", "\(d) \(rate)")
  }

  static func audio(_ plain: (String, Double) -> Project, _ dir: URL) async throws {
    // talk.mp4: tone 0-1, silence 1-3, tone 3-4, silence 4-6.
    var p = plain(dir.appending(path: "talk.mp4").path, 6)
    let gaps = try await p.silences()
    check(gaps.count == 2 && near(gaps[0].start, 1.18, 0.1) && near(gaps[0].end, 2.82, 0.1), "finds real pauses", "\(gaps)")
    p.clips = p.removing(gaps)
    check(p.duration > 2 && p.duration < 3, "removes pauses", "\(p.duration)")
    let out = dir.appending(path: "tight.mp4")
    try await Render(p, limit: 320).exporter(false).export(to: out, as: .mp4)
    let level = try await loudness(out, window: 0.05)
    let still = level.filter { $0 < 0.002 }.count
    check(Double(still) * 0.05 < 0.9, "exported audio has no long gap", "\(still)")

    // Voice cleanup keeps timing and length.
    let voice = dir.appending(path: "voice.m4a")
    let clean = dir.appending(path: "clean.m4a")
    try await enhanceVoice(voice, to: clean)
    let a = try await loudness(voice, window: 0.01)
    let b = try await loudness(clean, window: 0.01)
    check(abs(a.count - b.count) <= 6, "cleanup keeps length", "\(a.count) \(b.count)")
    func score(_ s: Int) -> Double {
      var sum = 0.0
      var na = 0.0
      var nb = 0.0
      for i in 40..<(min(a.count, b.count) - 40) {
        sum += Double(a[i] * b[i + s])
        na += Double(a[i] * a[i])
        nb += Double(b[i + s] * b[i + s])
      }
      return sum / sqrt(na * nb)
    }
    let best = (-30...30).max { score($0) < score($1) }!
    check(abs(best) <= 3, "cleanup keeps sync", "\(best * 10) ms, \(score(best))")
    func noise(_ v: [Float]) -> Double { Double(v.sorted()[v.count / 12]) / Double(v.sorted()[v.count * 95 / 100]) }
    check(noise(b) < noise(a) * 0.5, "cleanup lowers background noise", "\(noise(a)) \(noise(b))")

    // Fades and added music.
    var m = plain(dir.appending(path: "slow.mp4").path, 5)
    m.layers = [Layer(path: dir.appending(path: "tone.m4a").path, video: false, length: 5, gain: 1, fade: 1.5)]
    let mixed = dir.appending(path: "mixed.mp4")
    try await Render(m, limit: 320).exporter(false).export(to: mixed, as: .mp4)
    let v = try await loudness(mixed, window: 0.1)
    check(v[2] < v[25] * 0.5 && v[46] < v[25] * 0.5 && v[25] > 0.01, "music fades in and out", "\(v[2]) \(v[25]) \(v[46])")

    // Microphone writer with a known signal.
    let file = dir.appending(path: "Take-x.mic.m4a")
    let mic = Mic(file)
    try mic.prepareWriter()
    var format: CMAudioFormatDescription?
    var asbd = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    for i in 0..<150 {
      let samples = (0..<960).map { Float(sin(Double(i * 960 + $0) * 0.06)) * 0.4 }
      var block: CMBlockBuffer?
      CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: 3840, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: 3840, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
      _ = samples.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: 3840) }
      var s: CMSampleBuffer?
      CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: 960, presentationTimeStamp: CMTime(value: CMTimeValue(500_000 + i * 960), timescale: 48000), packetDescriptions: nil, sampleBufferOut: &s)
      mic.append(s!, host: 77 + Double(i) * 0.02)
      try await Task.sleep(for: .milliseconds(1))
    }
    check(mic.level > 0.3 && mic.started == 77, "microphone level and start time")
    let strip = CGRect(x: 16, y: 674, width: 133, height: 166)
    check(
      isInStrip(strip, [CGRect(x: -6, y: 797, width: 64, height: 64), strip])
        && !isInStrip(CGRect(x: 290, y: 60, width: 1140, height: 760), [strip])
        && !isInStrip(strip, []), "Stage Manager strip")
    let cam = FaceCamera()
    check(cam.preview.session === cam.session, "camera preview joins before recording")
    if let device = AVCaptureDevice.default(for: .audio) {
      let delay = inputLatency(device.uniqueID)
      check(delay > 0 && delay <= 0.5, "microphone latency", "\(delay)")
    }
    check(inputLatency("missing") == 0, "missing microphone has no latency")
    async let one = mic.finish()
    async let two = mic.finish()
    let both = await (one, two)
    let length = try await AVURLAsset(url: file).load(.duration).seconds
    check(both.0 && both.1, "stopping the microphone twice is safe")
    check(near(length, 3, 0.05), "microphone file length", "\(length)")
    let empty = Mic(dir.appending(path: "none.m4a"))
    let nothing = await empty.finish()
    check(!nothing, "empty microphone is reported")
  }

  @MainActor static func editor(_ path: String, _ dir: URL) async throws {
    let file = dir.appending(path: "Edit.macru")
    var start = Project(path: path, clips: [Span(start: 0, end: 6)])
    start.name = "Test"
    try Editor.write(start, to: file)
    let e = Editor()
    e.load(file)
    guard e.project != nil else { fatalError(e.error ?? "") }
    func pause(_ ms: Int = 330) async { try? await Task.sleep(for: .milliseconds(ms)) }
    e.seek(3)
    e.split()
    check(e.project?.clips.count == 2 && e.selection == .clip(1), "split selects the new clip")
    await pause()
    e.deleteSelection()
    check(near(e.project!.duration, 3), "delete clip")
    e.selection = .clip(0)
    e.deleteSelection()
    check(e.project!.clips.count == 1 && e.notice != nil, "last clip is protected")
    await pause()
    e.back()
    check(e.project?.clips.count == 2, "undo restores the clip")
    e.back()
    check(e.project?.clips.count == 1 && near(e.project!.duration, 6), "second undo")
    e.forward()
    check(e.project?.clips.count == 2, "redo")
    await pause()

    let steps = e.undo.count
    for i in 0..<40 {
      e.edit { $0.padding = 0.05 + Double(i) * 0.005 }
      try? await Task.sleep(for: .milliseconds(12))
    }
    await pause()
    check(e.undo.count == steps + 1, "one slider drag is one undo step", "\(e.undo.count - steps)")
    check(near(e.stage.box.minX / e.stage.size.width, 0.245, 0.01), "preview follows the slider", "\(e.stage.box)")

    e.seek(1)
    e.addZoom()
    let first = e.project!.zooms![0]
    e.seek(4.5)
    e.addZoom()
    check(e.project!.zooms!.count == 2, "zooms are added at the playhead")
    e.setZoom(first.id, start: 3, end: 9)
    let zooms = e.project!.zooms!.sorted { $0.start < $1.start }
    check(zooms[0].end <= zooms[1].start + 0.0001 && zooms[0].end > zooms[0].start, "dragged zoom cannot overlap", "\(zooms)")
    e.setZoom(first.id, start: -5, end: -5 + (zooms[0].end - zooms[0].start))
    check(e.project!.zooms!.allSatisfy { $0.start >= 0 && $0.end <= 6.001 }, "zoom stays inside the movie")

    await pause()
    e.addMark(.arrow, [Focus(t: 0, x: 0.1, y: 0.1), Focus(t: 0, x: 0.5, y: 0.5)])
    guard case .mark(let id) = e.selection else { fatalError() }
    e.setMark(id) { $0.start = -4; $0.end = 90 }
    let m = e.project!.marks![0]
    check(m.start == 0 && m.end <= 6.001, "drawing range is limited", "\(m.start) \(m.end)")
    e.duplicateSelection()
    check(e.project!.marks!.count == 2, "duplicate drawing")
    e.setMark(id) { $0.width = 9 }
    check(e.project!.marks![0].width < 1, "invalid drawing change is ignored")
    e.addCaption()
    e.selection = .clip(0)
    e.trimClip(0, start: -3, end: 99)
    check(e.project!.clips[0].start == 0 && e.project!.clips[0].end <= 6.001, "trim stays inside the movie")
    await pause(700)
    let disk = try JSONDecoder().decode(Project.self, from: Data(contentsOf: file))
    check(disk == e.project, "autosave writes every edit")

    let srt = dir.appending(path: "bn.srt")
    try Data("\u{FEFF}1\r\n00:00:00,500 --> 00:00:01,250\r\n<i>স্বাগতম</i>\r\nsecond line\r\n\r\nbad\r\n\r\n00:01.500 --> 00:02.000\r\nshort time\r\n\r\n9\r\n00:59:00,000 --> 00:59:01,000\r\nlate\r\n".utf8).write(to: srt)
    e.loadSRT(srt)
    let cues = e.project!.timelineCaptions
    check(cues.count == 2 && cues[0].text == "স্বাগতম\nsecond line" && near(cues[0].start, 0.5) && near(cues[1].end, 2), "SRT import", "\(cues)")
    let again = parseSRT(e.project!.srt)
    check(again.map(\.text) == cues.map(\.text) && near(again[0].end, cues[0].end, 0.002), "SRT export and import match")

    // Exports never damage the source and leave no partial file.
    let size = try FileManager.default.attributesOfItem(atPath: path)[.size] as! Int
    await e.export(e.project!, to: URL(fileURLWithPath: path), ExportOptions(limit: 640))
    let after = try FileManager.default.attributesOfItem(atPath: path)[.size] as! Int
    check(e.error != nil && after == size, "original cannot be overwritten")
    e.error = nil
    let out = dir.appending(path: "editor.mp4")
    try Data("old".utf8).write(to: out)
    await e.export(e.project!, to: out, ExportOptions(limit: 640))
    check(e.saved == out && AVURLAsset(url: out).duration.seconds > 1, "export replaces an older file", e.error ?? "")
    let gif = dir.appending(path: "editor.gif")
    var short = e.project!
    short.clips = [Span(start: 0, end: 1.5)]
    await e.export(short, to: gif, ExportOptions(gif: true, limit: 320))
    let frames = CGImageSourceCreateWithURL(gif as CFURL, nil).map(CGImageSourceGetCount) ?? 0
    check(frames == 23, "GIF frames", "\(frames)")
    let source = CGImageSourceCreateWithURL(gif as CFURL, nil)
    let length = (0..<frames).reduce(0.0) { sum, i in
      let info = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, i, nil) } as? [CFString: Any]
      let g = info?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
      return sum + (g?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0)
    }
    check(near(length, 1.5, 0.025), "GIF keeps the real speed", "\(length)")
    let stop = dir.appending(path: "cancelled.mp4")
    let p = e.project!
    let task = Task { await e.export(p, to: stop, ExportOptions(limit: 3840, fps: 60)) }
    try await Task.sleep(for: .milliseconds(60))
    e.cancel()
    await task.value
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".") && $0.count > 30 }
    check(!FileManager.default.fileExists(atPath: stop.path) && leftovers.isEmpty && e.error == nil && e.progress == nil, "cancelled export leaves nothing", "\(leftovers) \(e.error ?? "")")

    let missing = dir.appending(path: "Missing.macru")
    try Editor.write(Project(path: "/none/x.mp4", clips: [Span(start: 0, end: 1)]), to: missing)
    e.load(missing)
    check(e.error?.contains("missing") == true && e.project?.name == "Test", "missing movie keeps the open edit")
    e.error = nil
    try Data("junk".utf8).write(to: dir.appending(path: "junk.macru"))
    e.load(dir.appending(path: "junk.macru"))
    check(e.error != nil && e.project != nil, "damaged project is reported")
    e.close()
    check(e.project == nil, "close")

    let items = Library.scan([dir])
    check(items.contains { $0.name == "Test" } && !items.contains { $0.url.lastPathComponent == "Missing.macru" }, "library lists valid projects")
    let r = Recorder()
    let d = UserDefaults(suiteName: "org.macru.test")!
    r.fps = 30
    r.cap = 3840
    r.mic = true
    r.persist(d)
    let s = Recorder()
    s.restore(d)
    check(s.fps == 30 && s.cap == 3840 && s.mic, "recording options are remembered")
    d.set(["fps": 7, "cap": -1, "delay": 99], forKey: "recorder")
    s.restore(d)
    check(s.fps == 60 && s.cap == 2560 && s.delay == 3, "bad saved options fall back")
    d.removePersistentDomain(forName: "org.macru.test")
  }
}
