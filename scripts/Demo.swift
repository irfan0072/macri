import AVFoundation
import AppKit

/// Makes the README demo with the same renderer the app uses for export.
@main struct Demo {
  static func main() async throws {
    let args = CommandLine.arguments
    let dir = URL(fileURLWithPath: args[1])
    let movie = args[2]
    let face = args[3]
    func save(_ g: AVAssetImageGenerator, _ t: Double, _ name: String) async throws {
      let image = try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
      // Round the corners like the other README pictures.
      let box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
      let c = CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      if name.hasPrefix("f") {
        c.addPath(CGPath(roundedRect: box, cornerWidth: 27, cornerHeight: 27, transform: nil))
        c.clip()
      }
      c.draw(image, in: box)
      try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(
        to: dir.appending(path: name))
    }
    func generator(_ p: Project, _ limit: Int) throws -> AVAssetImageGenerator {
      let r = try Render(p, limit: Double(limit))
      let g = AVAssetImageGenerator(asset: r.asset)
      g.videoComposition = r.video
      g.requestedTimeToleranceBefore = .zero
      g.requestedTimeToleranceAfter = .zero
      return g
    }
    // The pointer rests, clicks the tallest bar, then clicks Share report.
    let stops: [(Double, Double, Double)] = [
      (0, 0.42, 0.84), (0.7, 0.42, 0.84), (1.7, 0.694, 0.6), (3.6, 0.694, 0.6), (4.7, 0.9, 0.092),
      (6.8, 0.9, 0.092), (7.8, 0.42, 0.84), (8, 0.42, 0.84),
    ]
    var p = Project(path: movie, clips: [Span(start: 0, end: 8)])
    p.cursor = (0..<480).map { i in
      let t = Double(i) / 60
      let n = max(1, stops.firstIndex { $0.0 > t } ?? stops.count - 1)
      let (a, b) = (stops[n - 1], stops[n])
      let k = (t - a.0) / (b.0 - a.0)
      let e = k * k * (3 - 2 * k)
      return Focus(t: t, x: a.1 + (b.1 - a.1) * e, y: a.2 + (b.2 - a.2) * e)
    }
    p.smoothing = 0.3
    p.cursorScale = 1.6
    p.points = [Focus(t: 1.8, x: 0.694, y: 0.6), Focus(t: 4.8, x: 0.9, y: 0.092)]
    p.zooms = autoZooms(p.points)
    p.layers = [Layer(path: face, video: true, length: 8, size: 0.26)]
    p.captions = [
      Caption(text: "Friday was our best day", start: 1.5, end: 3.9),
      Caption(text: "Now share it with the team", start: 4.4, end: 6.9),
    ]
    let g = try generator(p, 1080)
    for i in 0..<160 { try await save(g, Double(i) / 20, String(format: "f%03d.png", i)) }

    var draw = Project(path: movie, clips: [Span(start: 0, end: 8)])
    func at(_ x: Double, _ y: Double) -> Focus { Focus(t: 0, x: x, y: y) }
    draw.marks = [
      Mark(kind: .box, points: [at(0.205, 0.17), at(0.45, 0.38)], start: 0, end: 8, color: 0xffb020),
      Mark(kind: .arrow, points: [at(0.56, 0.52), at(0.65, 0.46)], start: 0, end: 8, width: 0.009),
      Mark(kind: .step, points: [at(0.45, 0.17)], start: 0, end: 8, width: 0.012, text: "1"),
      Mark(kind: .step, points: [at(0.54, 0.54)], start: 0, end: 8, width: 0.012, text: "2"),
    ]
    try await save(generator(draw, 1920), 2, "drawn.png")
    print("PASS demo")
  }
}
