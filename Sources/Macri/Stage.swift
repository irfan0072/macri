import AVKit
import SwiftUI

struct PlayerView: NSViewRepresentable {
  let player: AVPlayer
  func makeNSView(context: Context) -> AVPlayerView {
    let view = AVPlayerView()
    view.controlsStyle = .none
    // Live Text would analyze every paused frame and compete with drawing.
    view.allowsVideoFrameAnalysis = false
    view.player = player
    return view
  }
  func updateNSView(_ view: AVPlayerView, context: Context) {}
}

/// The preview with direct drawing, selection handles and camera placement.
struct Preview: View {
  @ObservedObject var ed: Editor
  @ObservedObject var head: Playhead
  @State private var draft: Mark?
  @State private var began = Date()
  @State private var grip: Grip?
  @State private var origin: Mark?
  @State private var layerOrigin: Layer?
  private enum Grip { case body, a, b }

  private func fit(_ size: CGSize) -> CGRect {
    let s = ed.stage.size
    let k = min(size.width / s.width, size.height / s.height)
    let w = s.width * k
    let h = s.height * k
    return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
  }
  private func source(_ p: CGPoint, _ size: CGSize) -> Focus {
    let s = ed.stage.source(CGPoint(x: p.x / size.width, y: p.y / size.height), ed.camera)
    return Focus(t: 0, x: min(1, max(0, s.x)), y: min(1, max(0, s.y)))
  }
  /// Where the full source picture sits in this view.
  private func area(_ size: CGSize) -> CGRect {
    let c = ed.camera
    let a = ed.stage.canvas(.zero, c)
    let b = ed.stage.canvas(CGPoint(x: 1, y: 1), c)
    return CGRect(
      x: a.x * size.width, y: a.y * size.height, width: (b.x - a.x) * size.width,
      height: (b.y - a.y) * size.height)
  }
  private func frame(_ m: Mark, _ size: CGSize) -> CGRect {
    let s = area(size)
    let b = bounds(m, s.size)
    return CGRect(x: s.minX + b.minX, y: s.minY + s.height - b.maxY, width: b.width, height: b.height)
  }
  private func spot(_ f: Focus, _ size: CGSize) -> CGPoint {
    let s = area(size)
    return CGPoint(x: s.minX + f.x * s.width, y: s.minY + f.y * s.height)
  }
  private var selected: Mark? {
    guard case .mark(let id) = ed.selection, !ed.playing,
      let m = ed.project?.marks?.first(where: { $0.id == id })
    else { return nil }
    let t = ed.rawTime
    return t >= m.start - 0.001 && t < m.end ? m : nil
  }
  private func hit(_ p: CGPoint, _ size: CGSize) -> Mark? {
    let t = ed.rawTime
    return ed.project?.marks?.last {
      t >= $0.start && t < $0.end && frame($0, size).insetBy(dx: -6, dy: -6).contains(p)
    }
  }
  private var layer: Layer? {
    guard ed.panel == .camera else { return nil }
    if case .layer(let id) = ed.selection {
      return ed.project?.layers?.first { $0.id == id && $0.video }
    }
    return ed.project?.layers?.first { $0.video }
  }
  private func drag(_ size: CGSize) -> some Gesture {
    DragGesture(minimumDistance: 0).onChanged { g in
      if let kind = ed.tool {
        let p = source(g.location, size)
        if draft == nil {
          ed.player.pause()
          began = Date()
          let a = source(g.startLocation, size)
          draft = Mark(
            kind: kind, points: kind.isFreehand || kind.isPoint ? [a] : [a, a], start: 0, end: 1,
            color: ed.color, width: ed.width, text: kind == .text ? "Text" : "")
        }
        if kind.isFreehand {
          draft?.points.append(Focus(t: Date().timeIntervalSince(began), x: p.x, y: p.y))
        } else if kind.isPoint {
          draft?.points[0] = p
        } else {
          draft?.points[1] = p
        }
        return
      }
      if let l = layer {
        if layerOrigin == nil { layerOrigin = l }
        guard let o = layerOrigin, hypot(g.translation.width, g.translation.height) > 2 else {
          return
        }
        let d = min(size.width, size.height) * o.size
        ed.setLayer(o.id) {
          $0.x = min(1, max(0, o.x + g.translation.width / max(1, size.width - d)))
          $0.y = min(1, max(0, o.y + g.translation.height / max(1, size.height - d)))
        }
        return
      }
      if grip == nil {
        if let m = selected {
          if m.points.count == 2, !m.kind.isFreehand {
            let a = spot(m.points[0], size)
            let b = spot(m.points[1], size)
            if hypot(a.x - g.startLocation.x, a.y - g.startLocation.y) < 12 { grip = .a }
            if hypot(b.x - g.startLocation.x, b.y - g.startLocation.y) < 12 { grip = .b }
          }
          if grip == nil, frame(m, size).insetBy(dx: -6, dy: -6).contains(g.startLocation) {
            grip = .body
          }
          origin = m
        }
        if grip == nil {
          if let m = hit(g.startLocation, size) {
            ed.player.pause()
            ed.selection = .mark(m.id)
            ed.panel = .draw
            origin = m
            grip = .body
          } else {
            return
          }
        }
      }
      guard let o = origin, let grip, hypot(g.translation.width, g.translation.height) > 1 else {
        return
      }
      let s = area(size)
      let dx = g.translation.width / s.width
      let dy = g.translation.height / s.height
      ed.setMark(o.id) { m in
        for i in o.points.indices
        where grip == .body || (grip == .a && i == 0) || (grip == .b && i == 1) {
          m.points[i].x = o.points[i].x + dx
          m.points[i].y = o.points[i].y + dy
        }
      }
    }.onEnded { g in
      if let d = draft {
        draft = nil
        if d.kind.isFreehand || d.kind.isPoint || hypot(d.rect.width, d.rect.height) > 0.01 {
          ed.addMark(d.kind, d.points)
        }
      } else if grip == nil, layerOrigin == nil, hypot(g.translation.width, g.translation.height) < 3
      {
        if case .mark = ed.selection { ed.selection = nil }
      }
      grip = nil
      origin = nil
      layerOrigin = nil
    }
  }
  var body: some View {
    GeometryReader { geo in
      let f = fit(geo.size)
      ZStack(alignment: .topLeading) {
        PlayerView(player: ed.player)
        Canvas { ctx, size in
          if let d = draft {
            let s = area(size)
            ctx.withCGContext { c in
              c.translateBy(x: s.minX, y: s.maxY)
              c.scaleBy(x: 1, y: -1)
              paint(d, c, s.size)
            }
          }
          if ed.tool == nil, let m = selected {
            let r = frame(m, size).insetBy(dx: -3, dy: -3)
            ctx.stroke(
              Path(roundedRect: r, cornerRadius: 3), with: .color(accent),
              style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            if m.points.count == 2, !m.kind.isFreehand {
              for p in m.points {
                let c = spot(p, size)
                let dot = Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
                ctx.fill(dot, with: .color(.white))
                ctx.stroke(dot, with: .color(accent), lineWidth: 2)
              }
            }
          }
        }.allowsHitTesting(false)
        Color.clear.contentShape(Rectangle()).gesture(drag(f.size))
          .onHover { inside in
            if ed.tool != nil && inside { NSCursor.crosshair.set() } else { NSCursor.arrow.set() }
          }
      }.frame(width: f.width, height: f.height)
        .clipShape(RoundedRectangle(cornerRadius: 6)).offset(x: f.minX, y: f.minY)
    }
  }
}

/// Draggable rectangle over a still frame, used for cropping.
struct CropSheet: View {
  @ObservedObject var ed: Editor
  @Environment(\.dismiss) private var dismiss
  @State private var crop = Crop()
  @State private var image: NSImage?
  @State private var start: Crop?
  private let least = 0.1
  private func corner(_ x: Bool, _ y: Bool, _ size: CGSize) -> some View {
    Circle().fill(.white).frame(width: 14, height: 14).shadow(radius: 2)
      .position(
        x: (crop.x + (x ? crop.w : 0)) * size.width, y: (crop.y + (y ? crop.h : 0)) * size.height
      )
      .gesture(
        DragGesture(coordinateSpace: .named("crop")).onChanged { g in
          let px = min(1, max(0, g.location.x / size.width))
          let py = min(1, max(0, g.location.y / size.height))
          if x {
            crop.w = max(least, px - crop.x)
          } else {
            let right = crop.x + crop.w
            crop.x = min(px, right - least)
            crop.w = right - crop.x
          }
          if y {
            crop.h = max(least, py - crop.y)
          } else {
            let bottom = crop.y + crop.h
            crop.y = min(py, bottom - least)
            crop.h = bottom - crop.y
          }
        })
  }
  var body: some View {
    VStack(spacing: 16) {
      HStack {
        Text("Crop").font(.system(size: 17, weight: .bold))
        Spacer()
        Button("Reset") { crop = Crop() }.buttonStyle(PillStyle())
      }
      ZStack {
        if let image {
          Image(nsImage: image).resizable().scaledToFit().overlay {
            GeometryReader { geo in
              let r = CGRect(
                x: crop.x * geo.size.width, y: crop.y * geo.size.height,
                width: crop.w * geo.size.width, height: crop.h * geo.size.height)
              ZStack {
                Path { p in
                  p.addRect(CGRect(origin: .zero, size: geo.size))
                  p.addRect(r)
                }.fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                Rectangle().stroke(.white, lineWidth: 1.5)
                  .contentShape(Rectangle()).frame(width: r.width, height: r.height)
                  .position(x: r.midX, y: r.midY)
                  .gesture(
                    DragGesture(coordinateSpace: .named("crop")).onChanged { g in
                      let s = start ?? crop
                      start = s
                      crop.x = min(1 - s.w, max(0, s.x + g.translation.width / geo.size.width))
                      crop.y = min(1 - s.h, max(0, s.y + g.translation.height / geo.size.height))
                    }.onEnded { _ in start = nil })
                corner(false, false, geo.size)
                corner(true, false, geo.size)
                corner(false, true, geo.size)
                corner(true, true, geo.size)
              }.coordinateSpace(name: "crop")
            }
          }
        } else {
          ProgressView()
        }
      }.frame(width: 640, height: 400)
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.buttonStyle(PillStyle()).keyboardShortcut(.cancelAction)
        Button("Apply") {
          let c = crop
          ed.edit { $0.crop = c == Crop() ? nil : c }
          dismiss()
        }.buttonStyle(PillStyle(fill: accent)).keyboardShortcut(.defaultAction)
      }
    }.padding(22).preferredColorScheme(.dark).task {
      crop = ed.project?.crop ?? Crop()
      if let p = ed.project { image = await still(p.path, ed.rawTime, 1280) }
    }
  }
}
func still(_ path: String, _ t: Double, _ size: Double) async -> NSImage? {
  let gen = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
  gen.appliesPreferredTrackTransform = true
  gen.maximumSize = CGSize(width: size, height: size)
  guard let f = try? await gen.image(at: stamp(t)) else { return nil }
  return NSImage(cgImage: f.image, size: .zero)
}
