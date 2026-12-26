import AVFoundation
import AppKit
import CoreImage

struct Span: Codable, Equatable {
  var start: Double
  var end: Double
  /// Extra playback speed for this clip. Nil means normal speed.
  var rate: Double? = nil
  var length: Double { end - start }
  /// Length after the clip's own speed, before the project speed.
  var played: Double { length / (rate ?? 1) }
}
struct Project: Codable, Equatable {
  var path: String
  var clips: [Span]
  var points: [Focus] = []
  var segmentStarts: [Double]?
  var layers: [Layer]?
  var captions: [Caption]?
  var cursor: [Focus]?
  var smoothing: Double?
  var cursorScale: Double?
  var gains: [Double]?
  // Fields added after 0.4 stay optional so older projects still open.
  var name: String?
  var marks: [Mark]?
  var zooms: [Zoom]?
  var keys: [KeyPress]?
  var showKeys: Bool?
  var crop: Crop?
  var wallpaper: String?
  var colors: [Int]?
  var shadow: Double?
  var hideIdleCursor: Bool?
  var captionSize: Double?
  var captionTop: Bool?
  var logo: Logo?
  var zoom = 1.65, speed = 1.0, volume = 1.0
  var padding = 0.055, radius = 0.025
  var background = 0, ratio = 0
  var brightness = 0.0, saturation = 1.0, contrast = 1.0
  var title = ""
  var titleSeconds = 4.0
  var highlight = true
  var cover = false
  var left = 0.25, top = 0.25, width = 0.3, height = 0.12
  var duration: Double { clips.reduce(0) { $0 + $1.played } / speed }
  /// Maps edited time to original footage time.
  func original(_ time: Double) -> Double {
    var rest = time * speed
    for c in clips {
      if rest < c.played { return c.start + rest * (c.rate ?? 1) }
      rest -= c.played
    }
    return clips.last?.end ?? 0
  }
  func clipIndex(at time: Double) -> Int? {
    var rest = time * speed
    for (i, c) in clips.enumerated() {
      if rest < c.played { return i }
      rest -= c.played
    }
    return clips.indices.last
  }
  func slice(_ a: Double, _ b: Double) -> [Span] {
    var cursor = 0.0
    return clips.compactMap { c in
      defer { cursor += c.played }
      let k = c.rate ?? 1
      let start = max(0, a * speed - cursor) * k
      let end = min(c.length, (b * speed - cursor) * k)
      return end - start > 0.02
        ? Span(start: c.start + start, end: c.start + end, rate: c.rate) : nil
    }
  }
  /// Maps an original range to every place where it appears in the edit.
  func placed(_ from: Double, _ to: Double) -> [Span] {
    var offset = 0.0
    return clips.compactMap { c in
      defer { offset += c.played }
      let a = max(c.start, from)
      let b = min(c.end, to)
      guard b > a else { return nil }
      let k = c.rate ?? 1
      return Span(
        start: (offset + (a - c.start) / k) / speed, end: (offset + (b - c.start) / k) / speed)
    }
  }
  /// Cuts original footage ranges out of every clip.
  func removing(_ gaps: [Span]) -> [Span] {
    clips.flatMap { c -> [Span] in
      var out = [Span]()
      var at = c.start
      for g in gaps.sorted(by: { $0.start < $1.start }) where g.end > at && g.start < c.end {
        if g.start - at > 0.05 { out.append(Span(start: at, end: g.start, rate: c.rate)) }
        at = max(at, g.end)
      }
      if c.end - at > 0.05 { out.append(Span(start: at, end: c.end, rate: c.rate)) }
      return out
    }
  }
  var markers: [Focus] {
    let ordered = points.sorted { $0.t < $1.t }
    var offset = 0.0
    return clips.flatMap { c -> [Focus] in
      defer { offset += c.played }
      let lo = (ordered.indexBefore(c.start.nextDown) ?? -1) + 1
      let hi = (ordered.indexBefore(c.end.nextDown) ?? -1) + 1
      guard hi > lo else { return [] }
      return ordered[lo..<hi].map {
        Focus(t: (offset + ($0.t - c.start) / (c.rate ?? 1)) / speed, x: $0.x, y: $0.y)
      }
    }
  }
}
struct Logo: Codable, Equatable {
  var path: String
  var x = 0.97, y = 0.03, size = 0.1, opacity = 0.9
}
/// Converts between the preview canvas and the source picture.
struct Stage {
  var size = CGSize(width: 16, height: 9)
  var box = CGRect(x: 0, y: 0, width: 16, height: 9)
  var crop = Crop()
  func shift(_ c: Camera) -> CGPoint {
    let x = (c.x - crop.x) / crop.w
    let y = 1 - (c.y - crop.y) / crop.h
    return CGPoint(
      x: min(0, max(1 - c.z, 0.5 - x * c.z)), y: min(0, max(1 - c.z, 0.5 - y * c.z)))
  }
  /// p is a fraction of the canvas from the top left. The result is a fraction of the source.
  func source(_ p: CGPoint, _ c: Camera) -> CGPoint {
    let d = shift(c)
    let u = ((p.x * size.width - box.minX) / box.width - d.x) / c.z
    let v = (((1 - p.y) * size.height - box.minY) / box.height - d.y) / c.z
    return CGPoint(x: crop.x + u * crop.w, y: crop.y + (1 - v) * crop.h)
  }
  func canvas(_ p: CGPoint, _ c: Camera) -> CGPoint {
    let d = shift(c)
    let u = (p.x - crop.x) / crop.w
    let v = 1 - (p.y - crop.y) / crop.h
    return CGPoint(
      x: (box.minX + (u * c.z + d.x) * box.width) / size.width,
      y: 1 - (box.minY + (v * c.z + d.y) * box.height) / size.height)
  }
}
func stamp(_ value: Double) -> CMTime { CMTime(seconds: value, preferredTimescale: 60000) }
func clockText(_ v: Double) -> String {
  let n = Int(max(0, v.isFinite ? v * 10 : 0))
  return String(format: "%02d:%02d.%d", n / 600, n / 10 % 60, n % 10)
}
let palettes = [
  [0x4134ac, 0xf38ea4], [0x063747, 0x29c6ad], [0x7b251d, 0xffb951], [0x101116, 0x292a32],
  [0xd0d3df, 0xffffff], [0, 0], [0x1b3fd6, 0x7fd0ff], [0xff7a59, 0xffd86b], [0x0f2027, 0x4b79a1],
  [0x42275a, 0xd38bb8], [0x134e5e, 0x9fd98b], [0xfbc2eb, 0xa6c1ee],
]
func ink(_ hex: Int) -> CIColor {
  CIColor(
    red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255
  )
}
func rounded(_ rect: CGRect, _ radius: Double, _ color: CIColor) -> CIImage {
  CIFilter(
    name: "CIRoundedRectangleGenerator",
    parameters: ["inputExtent": CIVector(cgRect: rect), "inputRadius": radius, "inputColor": color])!
    .outputImage!
}
func labelImage(_ title: String, _ size: CGSize, scale: Double = 1, y: Double = 0.09) -> CIImage? {
  guard !title.isEmpty else { return nil }
  let font = NSFont.systemFont(
    ofSize: min(size.width / 19, size.height / 14) * scale, weight: .semibold)
  let text = NSAttributedString(
    string: title, attributes: [.font: font, .foregroundColor: NSColor.white])
  guard
    let glyphs = CIFilter(
      name: "CIAttributedTextImageGenerator",
      parameters: ["inputText": text, "inputScaleFactor": 1])?.outputImage, glyphs.extent.width > 0
  else { return nil }
  let image = glyphs.transformed(
    by: .init(
      scaleX: min(1, size.width * 0.85 / glyphs.extent.width),
      y: min(1, size.width * 0.85 / glyphs.extent.width)))
  let t = image.transformed(
    by: .init(
      translationX: size.width / 2 - image.extent.midX, y: size.height * y - image.extent.minY))
  let p = size.height * 0.016
  return t.composited(
    over: rounded(
      t.extent.insetBy(dx: -p * 1.5, dy: -p), p, CIColor(red: 0, green: 0, blue: 0, alpha: 0.82)))
}
private let wallpapers = NSCache<NSString, CIImage>()
/// Rasterizes once per size. Large photos must not be decoded for every frame.
private func wallpaperImage(_ file: String, _ canvas: CGRect) throws -> CIImage {
  let key = "\(file) \(canvas.width)x\(canvas.height)" as NSString
  if let hit = wallpapers.object(forKey: key) { return hit }
  guard
    let image = CIImage(
      contentsOf: URL(fileURLWithPath: file), options: [.applyOrientationProperty: true]),
    image.extent.width >= 1, image.extent.height >= 1
  else {
    throw Problem(
      "Missing background image: " + URL(fileURLWithPath: file).lastPathComponent
        + ". Choose another background.")
  }
  let k = max(canvas.width / image.extent.width, canvas.height / image.extent.height)
  let fitted = image.transformed(
    by: .init(
      a: k, b: 0, c: 0, d: k, tx: canvas.midX - image.extent.midX * k,
      ty: canvas.midY - image.extent.midY * k)
  ).cropped(to: canvas)
  guard let flat = CIContext().createCGImage(fitted, from: canvas) else {
    throw Problem("Cannot read the background image.")
  }
  let result = CIImage(cgImage: flat)
  wallpapers.countLimit = 4
  wallpapers.setObject(result, forKey: key)
  return result
}
struct Render {
  let asset: AVMutableComposition
  let video: AVMutableVideoComposition
  let mix: AVMutableAudioMix
  let stage: Stage
  let zoom: ZoomPath
  init(_ p: Project, limit: Double = 3840, fps wanted: Int? = nil) throws {
    let raw = AVURLAsset(url: URL(fileURLWithPath: p.path))
    guard (0...2).contains(p.volume), (-1...1).contains(p.brightness),
      (0...3).contains(p.saturation), (0...3).contains(p.contrast),
      (0...1).contains(p.smoothing ?? 0.5), p.duration.isFinite, p.duration > 0,
      p.duration < 864000,
      (p.captions ?? []).allSatisfy({ $0.start >= 0 && $0.end > $0.start && $0.text.count <= 1024 }
      ),
      p.points.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }),
      p.title.count <= 1024, (p.marks ?? []).allSatisfy(\.valid),
      (p.zooms ?? []).allSatisfy({
        $0.start >= 0 && $0.end > $0.start && (1...8).contains($0.scale ?? 1)
          && (0...1).contains($0.x) && (0...1).contains($0.y)
      }), (p.crop ?? Crop()).valid, (0...1).contains(p.shadow ?? 0.5),
      (0.4...2.5).contains(p.captionSize ?? 1),
      p.colors.map({ $0.count == 2 }) ?? true
    else { throw Problem("Invalid caption, timeline or image adjustment.") }
    guard let src = raw.tracks(withMediaType: .video).first, raw.duration.seconds.isFinite,
      !p.clips.isEmpty,
      p.clips.allSatisfy({
        $0.start >= 0 && $0.end <= raw.duration.seconds + 0.001 && $0.length > 0
          && (0.1...16).contains($0.rate ?? 1)
      }),
      (0.25...4).contains(p.speed), (0...4).contains(p.ratio),
      palettes.indices.contains(p.background),
      (0...0.4).contains(p.padding), (1...4).contains(p.zoom), (0...0.5).contains(p.radius),
      [p.left, p.top, p.width, p.height].allSatisfy({ (0...1).contains($0) })
    else { throw Problem("Invalid edit or unavailable source movie.") }
    let movie = AVMutableComposition()
    guard
      let track = movie.addMutableTrack(
        withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
    else { throw Problem("Cannot create track.") }
    let audio = raw.tracks(withMediaType: .audio).compactMap { a in
      movie.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        .map { (a, $0) }
    }
    let audioMix = AVMutableAudioMix()
    audioMix.inputParameters = audio.enumerated().map { i, pair in
      let dest = pair.1
      let params = AVMutableAudioMixInputParameters(track: dest)
      let level = (p.gains ?? []).indices.contains(i) ? p.gains![i] : 1.0
      params.setVolume(Float(min(1, max(0, p.volume * level))), at: .zero)
      return params
    }
    var cursor = CMTime.zero
    for clip in p.clips {
      let range = CMTimeRange(start: stamp(clip.start), end: stamp(clip.end))
      try track.insertTimeRange(range, of: src, at: cursor)
      for (a, dest) in audio {
        let shared = CMTimeRangeGetIntersection(range, otherRange: a.timeRange)
        if shared.duration > .zero {
          try dest.insertTimeRange(shared, of: a, at: cursor + (shared.start - range.start))
        }
      }
      cursor = cursor + range.duration
    }
    track.preferredTransform = src.preferredTransform
    let pictures = try movie.addLayers(p, mix: audioMix)
    if p.clips.contains(where: { ($0.rate ?? 1) != 1 }) {
      // Retime from the end so earlier positions stay valid.
      var at = p.clips.reduce(0) { $0 + $1.length }
      for clip in p.clips.reversed() {
        at -= clip.length
        movie.scaleTimeRange(
          CMTimeRange(start: stamp(at), duration: stamp(clip.length)),
          toDuration: stamp(clip.played / p.speed))
      }
    } else {
      movie.scaleTimeRange(
        CMTimeRange(start: .zero, duration: cursor), toDuration: stamp(p.duration))
    }
    let natural = src.naturalSize.applying(src.preferredTransform)
    let crop = p.crop ?? Crop()
    let w = (abs(natural.width) * crop.w).rounded()
    let h = (abs(natural.height) * crop.h).rounded()
    guard w > 0 && h > 0 else { throw Problem("Invalid movie size.") }
    let ratio: Double = [Double(w / h), 16.0 / 9, 9.0 / 16, 1.0, 4.0 / 3][p.ratio]
    let major = min(limit, max(w, h))
    let rw: Double = major * min(1.0, ratio)
    let rh: Double = major / max(1.0, ratio)
    let size = CGSize(width: max(2, Int(rw) / 2 * 2), height: max(2, Int(rh) / 2 * 2))
    let canvas = CGRect(origin: .zero, size: size)
    let unit = min(size.width, size.height)
    let scale: CGFloat = min(size.width / w, size.height / h) * (1 - 2 * p.padding)
    let box = CGRect(
      x: (size.width - w * scale) / 2, y: (size.height - h * scale) / 2, width: w * scale,
      height: h * scale)
    let pair = p.colors ?? palettes[p.background]
    let gradient = CIFilter(
      name: "CILinearGradient",
      parameters: [
        "inputPoint0": CIVector(x: 0, y: size.height), "inputPoint1": CIVector(x: size.width, y: 0),
        "inputColor0": ink(pair[0]), "inputColor1": ink(pair[1]),
      ])!.outputImage!.cropped(to: canvas)
    var backdrop = gradient
    if let file = p.wallpaper {
      backdrop = try wallpaperImage(file, canvas)
    }
    var badge: CIImage?
    if let logo = p.logo {
      guard let image = CIImage(contentsOf: URL(fileURLWithPath: logo.path)),
        image.extent.width >= 1, image.extent.height >= 1
      else {
        throw Problem("Missing logo: " + URL(fileURLWithPath: logo.path).lastPathComponent)
      }
      let k = unit * min(1, max(0.02, logo.size)) / image.extent.height
      let lw = image.extent.width * k
      let lh = image.extent.height * k
      badge = image.transformed(
        by: .init(
          a: k, b: 0, c: 0, d: k,
          tx: (size.width - lw) * min(1, max(0, logo.x)) - image.extent.minX * k,
          ty: (size.height - lh) * (1 - min(1, max(0, logo.y))) - image.extent.minY * k)
      ).applyingFilter(
        "CIColorMatrix",
        parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: min(1, max(0, logo.opacity)))])
    }
    let mask = rounded(box, p.radius * unit, .white)
    let shadow = rounded(
      box.offsetBy(dx: 0, dy: -unit * 0.012), p.radius * unit,
      CIColor(red: 0, green: 0, blue: 0, alpha: p.shadow ?? 0.5)
    ).applyingGaussianBlur(sigma: unit * 0.022)
    let base = shadow.composited(over: backdrop).cropped(to: canvas)
    let title = labelImage(p.title, size)
    let markers = p.markers
    let path = p.cursor ?? []
    let pointer = path.isEmpty ? nil : arrowImage()
    let painter = MarkPainter(p.marks ?? [])
    let zoomPath = ZoomPath(p.zooms ?? autoZooms(p.points), level: p.zoom, cursor: path)
    let place = Stage(size: size, box: box, crop: crop)
    let presses = p.showKeys ?? true ? (p.keys ?? []).sorted { $0.t < $1.t } : []
    let pressTimes = presses.map { Focus(t: $0.t, x: 0, y: 0) }
    let keyCache = CaptionCache(scale: 0.8, y: 0.2)
    let cues = (p.captions ?? []).sorted { $0.start < $1.start }
    let cache = CaptionCache(
      scale: p.captionSize ?? 1, y: p.captionTop == true ? 0.85 : 0.09)
    let times = cues.map { Focus(t: $0.start, x: 0, y: 0) }
    var pos = 0.0
    let lookup = p.clips.map { clip in
      defer { pos += clip.played }
      return Focus(t: pos, x: clip.start, y: clip.end)
    }
    let rates = p.clips.map { $0.rate ?? 1 }
    let draw: (CIImage, Double) -> CIImage = { input, t in
      let local = t * p.speed
      let index = lookup.indexBefore(local) ?? 0
      let span = lookup[index]
      let rawTime = min(span.y, max(span.x, span.x + (local - span.t) * rates[index]))
      var frame = input
      let r = frame.extent
      frame = frame.transformed(by: .init(translationX: -r.minX, y: -r.minY))
      if p.brightness != 0 || p.contrast != 1 || p.saturation != 1 {
        frame = frame.applyingFilter(
          "CIColorControls",
          parameters: [
            "inputBrightness": p.brightness, "inputSaturation": p.saturation,
            "inputContrast": p.contrast,
          ])
      }
      if p.cover {
        let rect = CGRect(
          x: r.width * p.left, y: r.height * (1 - p.top - p.height), width: r.width * p.width,
          height: r.height * p.height)
        frame = CIImage(color: .black).cropped(to: rect).composited(over: frame)
      }
      frame = painter.apply(frame, at: rawTime)
      if p.highlight, let i = markers.indexBefore(t), t - markers[i].t < 0.46 {
        let m = markers[i]
        let dt = t - m.t
        let d = min(r.width, r.height) * (0.035 + dt * 0.09)
        let dot = rounded(
          CGRect(
            x: r.width * m.x - d / 2, y: r.height * (1 - m.y) - d / 2, width: d, height: d),
          d / 2, CIColor(red: 1, green: 0.78, blue: 0.16, alpha: 0.65 * (1 - dt / 0.46)))
        frame = dot.composited(over: frame)
      }
      if let pointer, let pos = path.position(rawTime, smoothing: p.smoothing ?? 0.5),
        (p.cursorScale ?? 1) > 0, p.hideIdleCursor != true || path.moved(near: rawTime)
      {
        let f = min(r.width, r.height) * 0.048 * min(4, p.cursorScale ?? 1) / pointer.extent.height
        frame = pointer.transformed(
          by: .init(
            a: f, b: 0, c: 0, d: f, tx: pos.x * r.width - 2 * f,
            ty: (1 - pos.y) * r.height - pointer.extent.height * f + 2 * f)
        ).composited(over: frame)
      }
      let cam = zoomPath.at(rawTime, rate: rates[index] * p.speed)
      let d = place.shift(cam)
      let kx = box.width * cam.z / (r.width * crop.w)
      let ky = box.height * cam.z / (r.height * crop.h)
      frame = frame.transformed(
        by: .init(
          a: kx, b: 0, c: 0, d: ky, tx: box.minX + d.x * box.width - crop.x * r.width * kx,
          ty: box.minY + d.y * box.height - (1 - crop.y - crop.h) * r.height * ky))
      var result = frame.applyingFilter(
        "CIBlendWithAlphaMask",
        parameters: [kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: mask]
      ).cropped(to: canvas)
      if let i = times.indexBefore(rawTime), rawTime < cues[i].end,
        let caption = cache.image(cues[i].text, size)
      {
        result = caption.composited(over: result)
      } else if let title, t < p.titleSeconds {
        result = title.composited(over: result)
      }
      if let i = pressTimes.indexBefore(rawTime), rawTime - presses[i].t < 1.3,
        let label = keyCache.image(presses[i].text, size)
      {
        result = label.composited(over: result)
      }
      if let badge { result = badge.composited(over: result) }
      return result.cropped(to: canvas)
    }
    let comp: AVMutableVideoComposition
    if pictures.isEmpty {
      comp = AVMutableVideoComposition(
        asset: movie,
        applyingCIFiltersWithHandler: { req in
          req.finish(with: draw(req.sourceImage, req.compositionTime.seconds), context: nil)
        })
    } else {
      comp = AVMutableVideoComposition()
      comp.customVideoCompositorClass = LayerCompositor.self
      comp.instructions = [LayerInstruction(track, pictures, movie.duration, draw: draw)]
    }
    comp.renderSize = size
    let fps = src.nominalFrameRate
    // Screen capture only stores changed frames. A still screen can report a few fps,
    // which would make zooms and drawings stutter, so never render below a film rate.
    let rate: Float =
      wanted.map { Float(min(60, max(1, $0))) }
      ?? (fps.isFinite && fps > 33 ? 60 : fps.isFinite && fps >= 23.5 && fps < 26 ? fps.rounded() : 30)
    comp.frameDuration = CMTime(value: 1, timescale: Int32(rate))
    asset = movie
    video = comp
    mix = audioMix
    stage = place
    zoom = zoomPath
  }
}
