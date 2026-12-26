import AVFoundation
import AppKit
import CoreImage

struct Layer: Codable, Equatable, Identifiable {
  var id = UUID()
  var path: String
  var video: Bool
  var start = 0.0
  var trim = 0.0
  var length: Double?
  var gain = 1.0
  var x = 0.95, y = 0.93, size = 0.3
  var round = true
  var mirror: Bool?
  var border: Bool?
  /// Keeps the full picture instead of a square crop.
  var wide: Bool?
  /// Fade in and out, in seconds of the edited timeline.
  var fade: Double?
  var name: String?
}
struct Caption: Codable, Equatable, Identifiable {
  var id = UUID()
  var text: String
  var start: Double
  var end: Double
}
extension Project {
  var timelineCaptions: [Caption] {
    (captions ?? []).flatMap { cue in
      placed(cue.start, cue.end).map { Caption(text: cue.text, start: $0.start, end: $0.end) }
    }.sorted { $0.start < $1.start }
  }
  var srt: String {
    func format(_ t: Double) -> String {
      let n = Int((t * 1000).rounded())
      return String(
        format: "%02d:%02d:%02d,%03d", n / 3_600_000, n / 60000 % 60, n / 1000 % 60, n % 1000)
    }
    return timelineCaptions.enumerated().map { i, c in
      "\(i+1)\n\(format(c.start)) --> \(format(c.end))\n\(c.text)\n"
    }.joined(separator: "\n")
  }
}

/// Reads SubRip files, including Windows line endings and missing numbers.
func parseSRT(_ text: String) -> [Caption] {
  func seconds(_ s: Substring) -> Double? {
    let clean = s.trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? ""
    let parts = clean.replacingOccurrences(of: ",", with: ".").split(separator: ":").map {
      Double($0)
    }
    guard (2...3).contains(parts.count), !parts.contains(where: { $0 == nil }) else { return nil }
    return parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
  }
  let lines = text.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(
    of: "\r\n", with: "\n"
  ).replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
  var out = [Caption]()
  var i = 0
  while i < lines.count {
    guard let arrow = lines[i].range(of: "-->"),
      let a = seconds(lines[i][..<arrow.lowerBound]), let b = seconds(lines[i][arrow.upperBound...])
    else {
      i += 1
      continue
    }
    i += 1
    var body = [String]()
    while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
      body.append(lines[i])
      i += 1
    }
    let words = body.joined(separator: "\n").replacingOccurrences(
      of: "<[^>]+>", with: "", options: .regularExpression)
    if a >= 0, b > a, b < 864000, !words.isEmpty {
      out.append(Caption(text: String(words.prefix(1024)), start: a, end: b))
    }
  }
  return out
}
extension Array where Element == Focus {
  func indexBefore(_ t: Double) -> Int? {
    var a = 0
    var b = count
    while a < b {
      let i = (a + b) / 2
      if self[i].t <= t { a = i + 1 } else { b = i }
    }
    return a == 0 ? nil : a - 1
  }
  /// True when the pointer moved within the last two seconds or is about to move.
  func moved(near t: Double) -> Bool {
    guard let i = indexBefore(t) else { return false }
    let here = self[i]
    var j = i
    while j > 0, t - self[j].t < 2 {
      if hypot(self[j].x - here.x, self[j].y - here.y) > 0.002 { return true }
      j -= 1
    }
    if t - here.t < 2, i == 0 { return true }
    j = i
    while j + 1 < count, self[j].t - t < 0.25 {
      j += 1
      if hypot(self[j].x - here.x, self[j].y - here.y) > 0.002 { return true }
    }
    return false
  }
  func position(_ t: Double, smoothing: Double) -> CGPoint? {
    guard let i = indexBefore(t), self[i].x >= 0 else { return nil }
    var x = 0.0
    var y = 0.0
    var sum = 0.0
    let span = Swift.max(0.001, smoothing * 0.12)
    if smoothing <= 0 { return CGPoint(x: self[i].x, y: self[i].y) }
    for j in Swift.max(0, i - 8)...Swift.min(count - 1, i + 8) {
      let s = self[j]
      if s.x < 0 { continue }
      let w = exp(-pow((s.t - t) / span, 2))
      x += s.x * w
      y += s.y * w
      sum += w
    }
    if sum < 0.001 { return CGPoint(x: self[i].x, y: self[i].y) }
    return CGPoint(x: x / sum, y: y / sum)
  }
}

struct Picture {
  let id: CMPersistentTrackID
  let transform: CGAffineTransform
  let layer: Layer
  func place(_ image: CIImage, over background: CIImage) -> CIImage {
    var img = image.transformed(by: transform)
    if layer.mirror == true { img = img.transformed(by: .init(scaleX: -1, y: 1)) }
    let frame = background.extent
    let d = min(frame.width, frame.height) * layer.size
    let aspect = img.extent.width / img.extent.height
    let wide = layer.wide == true
    let w = min(frame.width, wide && aspect > 1 ? d * aspect : d)
    let h = min(frame.height, wide && aspect < 1 ? d / aspect : d)
    let scale = max(w / img.extent.width, h / img.extent.height)
    let box = CGRect(
      x: (frame.width - w) * layer.x, y: (frame.height - h) * (1 - layer.y), width: w, height: h)
    let radius = layer.round && !wide ? d / 2 : d * 0.08
    let crop = img.transformed(
      by: .init(
        a: scale, b: 0, c: 0, d: scale, tx: box.midX - img.extent.midX * scale,
        ty: box.midY - img.extent.midY * scale))
    var under = background
    if layer.border == true {
      let e = d * 0.022
      under = rounded(box.insetBy(dx: -e, dy: -e), radius + e, .white).composited(over: under)
    }
    return crop.applyingFilter(
      "CIBlendWithAlphaMask",
      parameters: [
        kCIInputMaskImageKey: rounded(box, radius, .white),
        kCIInputBackgroundImageKey: under,
      ]
    ).cropped(to: frame)
  }
}

final class LayerInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
  let timeRange: CMTimeRange
  let enablePostProcessing = false, containsTweening = true
  let passthroughTrackID = kCMPersistentTrackID_Invalid
  let requiredSourceTrackIDs: [NSValue]?
  let base: CMPersistentTrackID
  let orientation: CGAffineTransform
  let pictures: [Picture]
  let draw: (CIImage, Double) -> CIImage
  init(
    _ track: AVCompositionTrack, _ pictures: [Picture], _ duration: CMTime,
    draw: @escaping (CIImage, Double) -> CIImage
  ) {
    timeRange = CMTimeRange(start: .zero, duration: duration)
    base = track.trackID
    orientation = track.preferredTransform
    self.pictures = pictures
    self.draw = draw
    requiredSourceTrackIDs = ([track.trackID] + pictures.map { $0.id }).map { NSNumber(value: $0) }
  }
}
final class LayerCompositor: NSObject, AVVideoCompositing {
  private let context = CIContext(options: [.cacheIntermediates: false])
  private let queue = DispatchQueue(label: "org.macri.render")
  var sourcePixelBufferAttributes: [String: any Sendable]? {
    [
      kCVPixelBufferPixelFormatTypeKey as String: [
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_32BGRA,
      ]
    ]
  }
  var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
    [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
  }
  func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}
  func startRequest(_ req: AVAsynchronousVideoCompositionRequest) {
    queue.async { [self] in
      autoreleasepool {
        guard let instruction = req.videoCompositionInstruction as? LayerInstruction,
          let pixel = req.sourceFrame(byTrackID: instruction.base),
          let out = req.renderContext.newPixelBuffer()
        else {
          req.finish(with: Problem("Missing source frame"))
          return
        }
        let src = CIImage(cvPixelBuffer: pixel).transformed(by: instruction.orientation)
        var image = instruction.draw(src, req.compositionTime.seconds)
        for p in instruction.pictures {
          if let buffer = req.sourceFrame(byTrackID: p.id) {
            image = p.place(CIImage(cvPixelBuffer: buffer), over: image)
          }
        }
        context.render(
          image, to: out, bounds: image.extent, colorSpace: CGColorSpaceCreateDeviceRGB())
        req.finish(withComposedVideoFrame: out)
      }
    }
  }
}
extension AVMutableComposition {
  func addLayers(_ p: Project, mix: AVMutableAudioMix) throws -> [Picture] {
    var images = [Picture]()
    for l in p.layers ?? [] {
      guard (0...864000).contains(l.length ?? 0), (0.05...1).contains(l.size),
        (0...1).contains(l.x), (0...1).contains(l.y), (0...2).contains(l.gain),
        (0...864000).contains(l.start), (0...30).contains(l.fade ?? 0), (0...864000).contains(l.trim)
      else { throw Problem("Invalid layer settings") }
      let asset = AVURLAsset(url: URL(fileURLWithPath: l.path))
      let type: AVMediaType = l.video ? .video : .audio
      guard let src = asset.tracks(withMediaType: type).first,
        let dst = addMutableTrack(
          withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
      else { throw Problem("Missing layer: " + URL(fileURLWithPath: l.path).lastPathComponent) }
      var pos = 0.0
      for clip in p.clips {
        defer { pos += clip.length }
        let a = max(clip.start, l.start)
        let b = min(clip.end, l.start + (l.length ?? asset.duration.seconds))
        guard b > a else { continue }
        let start = stamp(a - l.start + l.trim)
        let range = CMTimeRangeGetIntersection(
          CMTimeRange(start: start, duration: stamp(b - a)), otherRange: src.timeRange)
        if range.duration > .zero {
          try dst.insertTimeRange(
            range, of: src, at: stamp(pos + a - clip.start) + (range.start - start))
        }
      }
      if dst.timeRange.duration <= .zero {
        removeTrack(dst)
        continue
      }
      if l.video {
        images.append(Picture(id: dst.trackID, transform: src.preferredTransform, layer: l))
      } else {
        let params = AVMutableAudioMixInputParameters(track: dst)
        params.setVolume(Float(l.gain), at: .zero)
        // Volume ramps use the edited timeline, because retiming happens before mixing.
        let places = p.placed(l.start, l.start + (l.length ?? asset.duration.seconds))
        if let f = l.fade, f > 0, let a = places.first?.start, let b = places.last?.end, b > a {
          let d = min(f, (b - a) / 2)
          params.setVolumeRamp(
            fromStartVolume: 0, toEndVolume: Float(l.gain),
            timeRange: CMTimeRange(start: stamp(a), duration: stamp(d)))
          params.setVolumeRamp(
            fromStartVolume: Float(l.gain), toEndVolume: 0,
            timeRange: CMTimeRange(start: stamp(b - d), duration: stamp(d)))
        }
        mix.inputParameters += [params]
      }
    }
    return images
  }
}

// A bounded cache keeps long transcripts from allocating an image for every cue.
final class CaptionCache {
  private let cache = NSCache<NSString, CIImage>()
  private let scale: Double
  private let y: Double
  init(scale: Double = 1, y: Double = 0.09) {
    self.scale = scale
    self.y = y
    cache.countLimit = 12
  }
  func image(_ text: String, _ size: CGSize) -> CIImage? {
    let key = text as NSString
    if let value = cache.object(forKey: key) { return value }
    guard let value = labelImage(text, size, scale: scale, y: y) else { return nil }
    cache.setObject(value, forKey: key)
    return value
  }
}

func arrowImage() -> CIImage? {
  guard
    let c = CGContext(
      data: nil, width: 96, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  else { return nil }
  c.setLineJoin(.round)
  c.move(to: CGPoint(x: 6, y: 121))
  for p in [
    CGPoint(x: 6, y: 25), CGPoint(x: 30, y: 48), CGPoint(x: 50, y: 5), CGPoint(x: 70, y: 14),
    CGPoint(x: 50, y: 56), CGPoint(x: 87, y: 56),
  ] { c.addLine(to: p) }
  c.closePath()
  c.setFillColor(gray: 0.06, alpha: 1)
  c.setStrokeColor(gray: 1, alpha: 1)
  c.setLineWidth(7)
  c.drawPath(using: .fillStroke)
  return c.makeImage().map { CIImage(cgImage: $0) }
}
