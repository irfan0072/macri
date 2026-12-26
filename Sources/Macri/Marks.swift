import AppKit
import CoreImage

/// A drawing made while recording or in the editor. Points are fractions of the source, measured from the top left.
struct Mark: Codable, Equatable, Identifiable {
  enum Kind: String, Codable, CaseIterable {
    case pen, highlighter, line, arrow, box, ellipse, text, step, blur, spotlight
    var isRegion: Bool { self == .blur || self == .spotlight }
    var isFreehand: Bool { self == .pen || self == .highlighter }
    var isPoint: Bool { self == .text || self == .step }
    var symbol: String {
      switch self {
      case .pen: "pencil.tip"
      case .highlighter: "highlighter"
      case .line: "line.diagonal"
      case .arrow: "arrow.up.right"
      case .box: "rectangle"
      case .ellipse: "circle"
      case .text: "textformat"
      case .step: "1.circle"
      case .blur: "eye.slash"
      case .spotlight: "flashlight.on.fill"
      }
    }
    var label: String {
      switch self {
      case .pen: "Pen"
      case .highlighter: "Highlighter"
      case .line: "Line"
      case .arrow: "Arrow"
      case .box: "Rectangle"
      case .ellipse: "Ellipse"
      case .text: "Text"
      case .step: "Step number"
      case .blur: "Blur"
      case .spotlight: "Spotlight"
      }
    }
  }
  var id = UUID()
  var kind: Kind
  /// For freehand strokes, t is the number of seconds after start.
  var points: [Focus]
  var start: Double
  var end: Double
  var color = 0xff3b30
  /// Fraction of the shorter source edge.
  var width = 0.007
  var text = ""

  var valid: Bool {
    !points.isEmpty && points.count <= 20000 && start.isFinite && end.isFinite && start >= 0
      && end > start && (0.0005...0.2).contains(width) && text.count <= 1024
      && (kind.isFreehand || kind.isPoint || points.count == 2)
      && points.allSatisfy { $0.x.isFinite && $0.y.isFinite && abs($0.x) < 10 && abs($0.y) < 10 }
  }
  var rect: CGRect {
    let xs = points.map(\.x)
    let ys = points.map(\.y)
    guard let a = xs.min(), let b = xs.max(), let c = ys.min(), let d = ys.max() else {
      return .zero
    }
    return CGRect(x: a, y: c, width: b - a, height: d - c)
  }
}

struct Zoom: Codable, Equatable, Identifiable {
  var id = UUID()
  var start: Double
  var end: Double
  var x: Double
  var y: Double
  /// Nil uses the project zoom level.
  var scale: Double?
  var follow = false
}
struct KeyPress: Codable, Equatable {
  var t: Double
  var text: String
}
struct Crop: Codable, Equatable {
  var x = 0.0, y = 0.0, w = 1.0, h = 1.0
  var valid: Bool {
    x >= 0 && y >= 0 && w >= 0.05 && h >= 0.05 && x + w <= 1.0001 && y + h <= 1.0001
  }
}

/// Turns clicks into editable zoom blocks. Nearby clicks share a block, distant ones pan.
func autoZooms(_ clicks: [Focus], cursor: [Focus] = [], limit: Double = .infinity) -> [Zoom] {
  var out = [Zoom]()
  var last = -100.0
  for c in clicks.sorted(by: { $0.t < $1.t }) where c.t < limit {
    let begin = max(0, c.t - 0.45)
    let finish = min(limit, c.t + 2.2)
    guard finish - begin > 0.3 else { continue }
    if let z = out.last, c.t - last < 3.2 {
      if hypot(z.x - c.x, z.y - c.y) < 0.22 || begin - z.start < 0.5 {
        out[out.count - 1].end = finish
      } else {
        out[out.count - 1].end = begin
        out.append(Zoom(start: begin, end: finish, x: c.x, y: c.y))
      }
    } else {
      out.append(Zoom(start: begin, end: finish, x: c.x, y: c.y))
    }
    last = c.t
  }
  return out
}

struct Camera: Equatable {
  var z = 1.0, x = 0.5, y = 0.5
}
func smoothstep(_ v: Double) -> Double {
  let u = min(1, max(0, v))
  return u * u * u * (u * (u * 6 - 15) + 10)
}
/// Evaluates zoom blocks sorted by start. rate compensates for retimed clips.
struct ZoomPath {
  let zooms: [Zoom]
  let level: Double
  let cursor: [Focus]
  private let starts: [Focus]
  init(_ zooms: [Zoom], level: Double, cursor: [Focus]) {
    self.zooms = zooms.sorted { $0.start < $1.start }
    self.level = level
    self.cursor = cursor
    starts = self.zooms.map { Focus(t: $0.start, x: 0, y: 0) }
  }
  private func target(_ z: Zoom, _ t: Double) -> CGPoint {
    if z.follow && !cursor.isEmpty {
      var x = 0.0
      var y = 0.0
      var n = 0.0
      for i in -6...6 {
        let s = min(z.end, max(z.start, t + Double(i) * 0.12))
        if let p = cursor.position(s, smoothing: 0) {
          x += p.x
          y += p.y
          n += 1
        }
      }
      if n > 0 { return CGPoint(x: x / n, y: y / n) }
    }
    return CGPoint(x: z.x, y: z.y)
  }
  func at(_ t: Double, rate: Double = 1) -> Camera {
    guard let i = starts.indexBefore(t) else { return Camera() }
    let z = zooms[i]
    guard t < z.end else { return Camera() }
    let length = max(0.02, min(0.65 * rate, (z.end - z.start) / 2))
    let p = target(z, t)
    let s = z.scale ?? level
    let k = smoothstep((t - z.start) / length)
    var cam: Camera
    if i > 0, z.start - zooms[i - 1].end < 0.06 {
      let old = zooms[i - 1]
      let q = target(old, old.end)
      cam = Camera(
        z: (old.scale ?? level) + (s - (old.scale ?? level)) * k, x: q.x + (p.x - q.x) * k,
        y: q.y + (p.y - q.y) * k)
    } else {
      cam = Camera(z: 1 + (s - 1) * k, x: p.x, y: p.y)
    }
    let joined = i + 1 < zooms.count && zooms[i + 1].start - z.end < 0.06
    if !joined { cam.z = 1 + (cam.z - 1) * smoothstep((z.end - t) / length) }
    return cam
  }
}

private func nsColor(_ hex: Int, _ alpha: Double = 1) -> NSColor {
  NSColor(
    srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
    blue: Double(hex & 255) / 255, alpha: alpha)
}
private func markText(_ m: Mark, _ unit: Double) -> NSAttributedString {
  let bright = ((m.color >> 16 & 255) * 3 + (m.color >> 8 & 255) * 6 + (m.color & 255)) / 10 > 160
  if m.kind == .step {
    return NSAttributedString(
      string: m.text.isEmpty ? "1" : m.text,
      attributes: [
        .font: NSFont.systemFont(ofSize: m.width * unit * 5, weight: .bold),
        .foregroundColor: bright ? NSColor.black : .white,
      ])
  }
  return NSAttributedString(
    string: m.text.isEmpty ? "Text" : m.text,
    attributes: [
      .font: NSFont.systemFont(ofSize: m.width * unit * 6, weight: .bold),
      .foregroundColor: nsColor(m.color),
    ])
}
/// Pixel bounds in a bottom-left coordinate space.
func bounds(_ m: Mark, _ size: CGSize) -> CGRect {
  let unit = min(size.width, size.height)
  let r = m.rect
  let box = CGRect(
    x: r.minX * size.width, y: (1 - r.maxY) * size.height, width: r.width * size.width,
    height: r.height * size.height)
  if m.kind == .text {
    let s = markText(m, unit).size()
    let pad = m.width * unit * 2
    return CGRect(
      x: box.minX, y: box.maxY - s.height - pad, width: s.width + pad * 2, height: s.height + pad)
  }
  if m.kind == .step {
    let d = m.width * unit * 9
    return CGRect(x: box.midX - d / 2, y: box.midY - d / 2, width: d, height: d)
  }
  if m.kind.isRegion { return box }
  let pad = m.width * unit * (m.kind == .highlighter ? 3 : m.kind == .arrow ? 6 : 2) + 2
  return box.insetBy(dx: -pad, dy: -pad)
}
/// Draws into a bottom-left coordinate space. Live drawing and export share this path.
func paint(_ m: Mark, _ c: CGContext, _ size: CGSize, elapsed: Double = .infinity) {
  let unit = min(size.width, size.height)
  let w = max(1, m.width * unit)
  func at(_ f: Focus) -> CGPoint { CGPoint(x: f.x * size.width, y: (1 - f.y) * size.height) }
  c.saveGState()
  defer { c.restoreGState() }
  c.setLineCap(.round)
  c.setLineJoin(.round)
  c.setLineWidth(w)
  let color = nsColor(m.color)
  c.setStrokeColor(color.cgColor)
  c.setFillColor(color.cgColor)
  let box = CGRect(
    x: m.rect.minX * size.width, y: (1 - m.rect.maxY) * size.height,
    width: m.rect.width * size.width, height: m.rect.height * size.height)
  switch m.kind {
  case .pen, .highlighter:
    let p = m.points.filter { $0.t <= elapsed }.map(at)
    guard let first = p.first else { return }
    if m.kind == .highlighter {
      c.setStrokeColor(nsColor(m.color, 0.42).cgColor)
      c.setFillColor(nsColor(m.color, 0.42).cgColor)
      c.setLineWidth(w * 5)
    }
    if p.count < 3 {
      c.move(to: first)
      c.addLine(to: CGPoint(x: p.last!.x + 0.01, y: p.last!.y))
    } else {
      c.move(to: first)
      for i in 1..<(p.count - 1) {
        c.addQuadCurve(
          to: CGPoint(x: (p[i].x + p[i + 1].x) / 2, y: (p[i].y + p[i + 1].y) / 2), control: p[i])
      }
      c.addLine(to: p.last!)
    }
    c.strokePath()
  case .line:
    guard m.points.count > 1 else { return }
    c.move(to: at(m.points[0]))
    c.addLine(to: at(m.points[1]))
    c.strokePath()
  case .arrow:
    guard m.points.count > 1 else { return }
    let a = at(m.points[0])
    let b = at(m.points[1])
    let length = hypot(b.x - a.x, b.y - a.y)
    guard length > 0.5 else { return }
    let ux = (b.x - a.x) / length
    let uy = (b.y - a.y) / length
    let head = min(length * 0.6, w * 5)
    let neck = CGPoint(x: b.x - ux * head, y: b.y - uy * head)
    c.move(to: a)
    c.addLine(to: CGPoint(x: b.x - ux * head * 0.8, y: b.y - uy * head * 0.8))
    c.strokePath()
    c.move(to: b)
    c.addLine(to: CGPoint(x: neck.x - uy * head * 0.55, y: neck.y + ux * head * 0.55))
    c.addLine(to: CGPoint(x: neck.x + uy * head * 0.55, y: neck.y - ux * head * 0.55))
    c.closePath()
    c.setLineWidth(w * 0.5)
    c.drawPath(using: .fillStroke)
  case .box:
    let r = min(w * 1.5, box.width / 2, box.height / 2)
    c.addPath(CGPath(roundedRect: box, cornerWidth: r, cornerHeight: r, transform: nil))
    c.strokePath()
  case .ellipse:
    c.strokeEllipse(in: box)
  case .text, .step:
    let b = bounds(m, size)
    let s = markText(m, unit)
    if m.kind == .step {
      c.fillEllipse(in: b.insetBy(dx: 1, dy: 1))
    } else {
      c.setFillColor(gray: 0, alpha: 0.72)
      let r = min(b.height / 4, w * 2)
      c.addPath(CGPath(roundedRect: b, cornerWidth: r, cornerHeight: r, transform: nil))
      c.fillPath()
    }
    let old = NSGraphicsContext.current
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    let t = s.size()
    s.draw(at: CGPoint(x: b.midX - t.width / 2, y: b.midY - t.height / 2))
    NSGraphicsContext.current = old
  case .blur, .spotlight:
    // Only the live overlay and editor handles outline these. Export applies a real filter.
    c.setLineWidth(2)
    c.setLineDash(phase: 0, lengths: [6, 5])
    c.stroke(box)
  }
}

final class MarkPainter {
  private let cache = NSCache<NSString, CIImage>()
  let marks: [Mark]
  init(_ marks: [Mark]) {
    self.marks = marks
    cache.countLimit = 24
  }
  func apply(_ input: CIImage, at t: Double) -> CIImage {
    let active = marks.filter { t >= $0.start && t < $0.end }
    guard !active.isEmpty else { return input }
    let area = input.extent
    var frame = input
    for m in active where m.kind == .blur {
      let r = bounds(m, area.size).integral.intersection(area)
      guard !r.isNull, r.width >= 1, r.height >= 1 else { continue }
      let cell = max(8, min(area.width, area.height) * 0.028)
      frame = frame.clampedToExtent()
        .applyingFilter(
          "CIPixellate",
          parameters: ["inputCenter": CIVector(x: r.minX, y: r.minY), "inputScale": cell]
        ).applyingGaussianBlur(sigma: cell * 0.5).cropped(to: r).composited(over: frame)
    }
    let lights = active.filter { $0.kind == .spotlight }
    if !lights.isEmpty {
      let level = lights.map { min((t - $0.start) / 0.25, ($0.end - t) / 0.25, 1) }.max() ?? 0
      let dark = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.62 * level)).cropped(
        to: area
      ).composited(over: frame)
      // Combine every opening in one mask so lights do not darken each other.
      var mask = CIImage.empty()
      for m in lights {
        let r = bounds(m, area.size)
        if r.width >= 1, r.height >= 1 {
          mask = rounded(r, min(r.width, r.height) * 0.08, .white).composited(over: mask)
        }
      }
      frame = frame.applyingFilter(
        "CIBlendWithAlphaMask",
        parameters: [kCIInputBackgroundImageKey: dark, kCIInputMaskImageKey: mask]
      ).cropped(to: area)
    }
    for m in active where !m.kind.isRegion {
      let drawing = m.kind.isFreehand ? m.points.last?.t ?? 0 : 0
      let local = t - m.start
      let step = local >= drawing ? -1 : Int(local * 60)
      guard let image = raster(m, step, area.size) else { continue }
      let fadeIn = m.kind.isFreehand ? 1 : min(1, local / 0.18 + 0.05)
      let alpha = min(fadeIn, max(0, (m.end - t) / 0.2), 1)
      frame =
        (alpha >= 1
        ? image
        : image.applyingFilter(
          "CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)]))
        .composited(over: frame)
    }
    return frame.cropped(to: area)
  }
  private func raster(_ m: Mark, _ step: Int, _ size: CGSize) -> CIImage? {
    let key = "\(m.id) \(step) \(Int(size.width))" as NSString
    if step < 0, let hit = cache.object(forKey: key) { return hit }
    let r = bounds(m, size).integral.intersection(CGRect(origin: .zero, size: size))
    guard !r.isNull, r.width >= 1, r.height >= 1,
      let c = CGContext(
        data: nil, width: Int(r.width), height: Int(r.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    c.translateBy(x: -r.minX, y: -r.minY)
    paint(m, c, size, elapsed: step < 0 ? .infinity : Double(step) / 60)
    guard let cg = c.makeImage() else { return nil }
    let image = CIImage(cgImage: cg).transformed(by: .init(translationX: r.minX, y: r.minY))
    if step < 0 { cache.setObject(image, forKey: key) }
    return image
  }
}
