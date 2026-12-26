import AVFoundation
import SwiftUI

/// Thumbnails and waveform for the source movie, loaded once per project.
@MainActor final class Strip: ObservableObject {
  @Published private(set) var images = [NSImage]()
  @Published private(set) var wave = [Float]()
  private(set) var duration = 0.0
  private var key = ""
  func load(_ p: Project, _ duration: Double) async {
    let id = p.path + p.voices.map(\.path).joined()
    guard id != key, duration > 0 else { return }
    let sameMovie = key.hasPrefix(p.path) && !images.isEmpty
    key = id
    self.duration = duration
    if !sameMovie {
      images = []
      let count = min(40, max(6, Int(duration)))
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: p.path)))
      gen.appliesPreferredTrackTransform = true
      gen.maximumSize = CGSize(width: 160, height: 100)
      let slack = stamp(duration / Double(count) / 2)
      gen.requestedTimeToleranceBefore = slack
      gen.requestedTimeToleranceAfter = slack
      var out = [NSImage]()
      for i in 0..<count {
        let t = stamp((Double(i) + 0.5) * duration / Double(count))
        if let f = try? await gen.image(at: t) {
          out.append(NSImage(cgImage: f.image, size: .zero))
        } else if let last = out.last {
          out.append(last)
        }
        guard id == key else { return }
      }
      images = out
    }
    let bins = max(50, min(1500, Int(duration / 0.04)))
    let voices = p.voices
    let result = await Task.detached(priority: .utility) { () -> [Float] in
      var total = [Float](repeating: 0, count: bins)
      for v in voices {
        guard let levels = try? await loudness(URL(fileURLWithPath: v.path), window: 0.02) else {
          continue
        }
        for (i, l) in levels.enumerated() {
          let local = Double(i) * 0.02 - v.trim
          guard local >= 0, local <= v.length ?? .infinity else { continue }
          let b = Int((local + v.start) / duration * Double(bins))
          if b >= 0, b < bins { total[b] = max(total[b], l) }
        }
      }
      let peak = total.max() ?? 0
      return peak > 0.0005 ? total.map { sqrt($0 / peak) } : []
    }.value
    if id == key { wave = result }
  }
}

private struct Bar: View {
  let width: Double
  let color: Color
  let label: String
  let symbol: String
  let selected: Bool
  /// Reports a finished drag as start and end changes in points.
  let changed: (Double, Double) -> Void
  let tapped: () -> Void
  var left = true
  var right = true
  @State private var a = 0.0
  @State private var b = 0.0
  private func edge(_ first: Bool) -> some View {
    RoundedRectangle(cornerRadius: 2).fill(.white.opacity(selected ? 0.95 : 0)).frame(
      width: 3, height: 12
    )
    .frame(width: 9).frame(maxHeight: .infinity).contentShape(Rectangle())
    .onHover { if $0 { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() } }
    .highPriorityGesture(
      DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { g in
        if first {
          a = min(width - 8, g.translation.width)
        } else {
          b = max(8 - width, g.translation.width)
        }
      }.onEnded { _ in
        changed(a, b)
        a = 0
        b = 0
      })
  }
  var body: some View {
    RoundedRectangle(cornerRadius: 6).fill(color.opacity(selected ? 0.95 : 0.6))
      .overlay(
        RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(selected ? 0.95 : 0), lineWidth: 1.5)
      )
      .overlay {
        HStack(spacing: 4) {
          if width > 26 { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
          if width > 60 { Text(label).font(.system(size: 11, weight: .medium)).lineLimit(1) }
        }.padding(.horizontal, 9).allowsHitTesting(false)
      }
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { g in
          if abs(g.translation.width) > 2 {
            a = g.translation.width
            b = g.translation.width
          }
        }.onEnded { _ in
          if a != 0 { changed(a, b) }
          a = 0
          b = 0
          tapped()
        }
      )
      .overlay(alignment: .leading) { if left && width > 16 { edge(true) } }
      .overlay(alignment: .trailing) { if right && width > 16 { edge(false) } }
      .frame(width: max(4, width - a + b)).offset(x: a)
      .accessibilityElement().accessibilityLabel(label).accessibilityAddTraits(.isButton)
      .accessibilityAction { tapped() }
  }
}

private struct ClipBar: View {
  let clip: Span
  let width: Double
  let selected: Bool
  @ObservedObject var strip: Strip
  let changed: (Double, Double) -> Void
  let tapped: (Double) -> Void
  @State private var a = 0.0
  @State private var b = 0.0
  private func edge(_ first: Bool) -> some View {
    UnevenRoundedRectangle(
      topLeadingRadius: first ? 8 : 0, bottomLeadingRadius: first ? 8 : 0,
      bottomTrailingRadius: first ? 0 : 8, topTrailingRadius: first ? 0 : 8
    ).fill(accent).overlay(Capsule().fill(.white).frame(width: 2.5, height: 16))
      .frame(width: 11).contentShape(Rectangle())
      .onHover { if $0 { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() } }
      .highPriorityGesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { g in
          if first {
            a = min(width - 14, g.translation.width)
          } else {
            b = max(14 - width, g.translation.width)
          }
        }.onEnded { _ in
          changed(a, b)
          a = 0
          b = 0
        })
  }
  var body: some View {
    Canvas { ctx, size in
      let n = strip.images.count
      if n > 0, let first = strip.images.first, first.size.height > 0, strip.duration > 0 {
        let w = max(20, size.height * first.size.width / first.size.height)
        var x = 0.0
        while x < size.width {
          let t = clip.start + (x + w / 2) / size.width * clip.length
          let i = min(n - 1, max(0, Int(t / strip.duration * Double(n))))
          ctx.draw(
            Image(nsImage: strip.images[i]), in: CGRect(x: x, y: 0, width: w, height: size.height))
          x += w
        }
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.28)))
      }
      let m = strip.wave.count
      if m > 0, strip.duration > 0 {
        var path = Path()
        for x in stride(from: 1.0, to: size.width, by: 3) {
          let t = clip.start + x / size.width * clip.length
          let i = min(m - 1, max(0, Int(t / strip.duration * Double(m))))
          let h = max(1, Double(strip.wave[i]) * size.height * 0.42)
          path.addRect(CGRect(x: x, y: size.height - h - 2, width: 1.6, height: h))
        }
        ctx.fill(path, with: .color(.white.opacity(0.75)))
      }
    }
    .background(Color(white: 0.2)).clipShape(RoundedRectangle(cornerRadius: 8))
    .overlay(
      RoundedRectangle(cornerRadius: 8).stroke(
        selected ? accent : .white.opacity(0.15), lineWidth: selected ? 2.5 : 1)
    )
    .overlay(alignment: .topLeading) {
      if let r = clip.rate, r != 1, width > 50 {
        Text(String(format: "%g×", r)).font(.system(size: 11, weight: .bold)).padding(3)
          .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 4)).padding(5)
          .padding(.leading, selected ? 10 : 0)
      }
    }
    .contentShape(Rectangle())
    .onTapGesture(coordinateSpace: .local) { p in tapped(p.x) }
    .overlay(alignment: .leading) { if selected && width > 40 { edge(true) } }
    .overlay(alignment: .trailing) { if selected && width > 40 { edge(false) } }
    .frame(width: max(3, width - a + b)).offset(x: a)
    .accessibilityElement().accessibilityLabel("Clip").accessibilityAddTraits(.isButton)
    .accessibilityAction { tapped(0) }
  }
}

private struct Needle: View {
  @ObservedObject var head: Playhead
  let unit: Double
  var body: some View {
    ZStack(alignment: .top) {
      Rectangle().fill(.white).frame(width: 1.5)
      UnevenRoundedRectangle(
        topLeadingRadius: 3, bottomLeadingRadius: 6, bottomTrailingRadius: 6, topTrailingRadius: 3
      ).fill(.white).frame(width: 11, height: 13)
    }.frame(width: 12).offset(x: head.time * unit - 6).allowsHitTesting(false)
  }
}
private struct TimeText: View {
  @ObservedObject var head: Playhead
  let total: Double
  var body: some View {
    HStack(spacing: 5) {
      Text(clockText(head.time)).foregroundStyle(.white)
      Text("/ " + clockText(total)).foregroundStyle(.secondary)
    }.font(.system(size: 13, weight: .medium)).monospacedDigit()
  }
}

/// Parts of one recording share a row, so a paused take still shows one microphone and one camera.
func layerRows(_ layers: [Layer]) -> [Int] {
  var rows = [[Layer]]()
  return layers.map { l in
    let end = l.start + (l.length ?? 0)
    let i = rows.firstIndex { row in
      row[0].video == l.video && row[0].name == l.name
        && row.allSatisfy { $0.start + ($0.length ?? 0) <= l.start + 0.05 || end <= $0.start + 0.05 }
    }
    guard let i else {
      rows.append([l])
      return rows.count - 1
    }
    rows[i].append(l)
    return i
  }
}
struct Timeline: View {
  @ObservedObject var ed: Editor
  let p: Project
  @StateObject private var strip = Strip()
  @State private var stretch = 1.0

  /// Grows with the number of rows so nothing hides below the edge.
  static func height(_ p: Project) -> Double {
    let marks = (lanes(p.marks ?? []).map(\.1).max() ?? -1) + 1
    let layers = (layerRows(p.layers ?? []).max() ?? -1) + 1
    let rows = marks + layers + ((p.captions ?? []).isEmpty ? 0 : 1)
    return min(342, 172 + Double(max(2, rows)) * 26)
  }
  private static func lanes(_ marks: [Mark]) -> [(Mark, Int)] {
    var ends = [Double]()
    return marks.sorted { $0.start < $1.start }.map { m in
      if let i = ends.firstIndex(where: { $0 <= m.start }) {
        ends[i] = m.end
        return (m, i)
      }
      if ends.count < 3 {
        ends.append(m.end)
        return (m, ends.count - 1)
      }
      return (m, 2)
    }
  }
  /// One bar for every place an original range appears after cuts.
  @ViewBuilder private func bars(
    _ start: Double, _ end: Double, _ unit: Double, _ y: Double, _ h: Double, _ color: Color,
    _ label: String, _ symbol: String, _ selection: Selection,
    _ changed: @escaping (Double, Double) -> Void
  ) -> some View {
    let spans = p.placed(start, end)
    ForEach(Array(spans.enumerated()), id: \.offset) { i, s in
      let k = p.clipIndex(at: (s.start + s.end) / 2).map { (p.clips[$0].rate ?? 1) * p.speed } ?? 1
      Bar(
        width: s.length * unit, color: color, label: label, symbol: symbol,
        selected: ed.selection == selection,
        changed: { a, b in changed(start + a / unit * k, end + b / unit * k) },
        tapped: {
          ed.selection = selection
          switch selection {
          case .zoom: ed.panel = .zoom
          case .mark: ed.panel = .draw
          case .caption: ed.panel = .captions
          case .layer(let id):
            ed.panel = p.layers?.first { $0.id == id }?.video == true ? .camera : .audio
          case .clip: break
          }
          if ed.time < s.start || ed.time >= s.end { ed.seek(s.start + min(0.3, s.length / 2)) }
        }, left: i == 0, right: i == spans.count - 1
      ).frame(height: h).offset(x: s.start * unit, y: y)
    }
  }
  private func ruler(_ unit: Double, _ width: Double) -> some View {
    Canvas { ctx, size in
      let steps = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600]
      let step = steps.first { $0 * unit >= 64 } ?? 7200
      var t = 0.0
      while t <= p.duration {
        let x = t * unit
        ctx.fill(
          Path(CGRect(x: x, y: size.height - 5, width: 1, height: 5)), with: .color(.gray))
        // Skip a label that would be cut off at the end.
        guard x + 30 <= size.width || t == 0 else { break }
        ctx.draw(
          Text(step < 1 ? String(format: "%.1f", t) : shortTime(t)).font(.system(size: 10))
            .foregroundStyle(.secondary), at: CGPoint(x: x + 4, y: 7), anchor: .leading)
        t += step
      }
    }.frame(width: width, height: 20).contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0).onChanged { g in
          ed.player.pause()
          ed.seek(g.location.x / unit)
        })
  }
  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 6) {
        Button(action: ed.play) { Image(systemName: ed.playing ? "pause.fill" : "play.fill") }
          .buttonStyle(IconStyle(size: 32)).help("Play or pause  Space").accessibilityLabel(
            ed.playing ? "Pause" : "Play")
        TimeText(head: ed.head, total: p.duration).padding(.trailing, 8)
        Button(action: ed.split) { Label("Split", systemImage: "scissors") }.buttonStyle(PillStyle())
          .keyboardShortcut("b").help("Split at the playhead  ⌘B")
        Button(action: ed.deleteSelection) { Image(systemName: "trash") }.buttonStyle(IconStyle())
          .disabled(ed.selection == nil).help("Delete selection  ⌫").accessibilityLabel(
            "Delete selection")
        if case .clip(let i) = ed.selection, p.clips.indices.contains(i) {
          Divider().frame(height: 18)
          Picker(
            "Clip speed",
            selection: Binding(
              get: { p.clips[i].rate ?? 1 },
              set: { v in
                ed.edit { if $0.clips.indices.contains(i) { $0.clips[i].rate = v == 1 ? nil : v } }
              })
          ) {
            ForEach([0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4, 8, 16], id: \.self) {
              Text(String(format: "%g×", $0)).tag($0)
            }
          }.fixedSize()
          Button {
            ed.moveClip(i, by: -1)
          } label: {
            Image(systemName: "arrow.left")
          }.buttonStyle(IconStyle()).disabled(i == 0).help("Move clip earlier")
            .accessibilityLabel("Move clip earlier")
          Button {
            ed.moveClip(i, by: 1)
          } label: {
            Image(systemName: "arrow.right")
          }.buttonStyle(IconStyle()).disabled(i == p.clips.count - 1).help("Move clip later")
            .accessibilityLabel("Move clip later")
        }
        Spacer()
        Button {
          ed.addZoom()
        } label: {
          Label("Add zoom", systemImage: "plus.magnifyingglass")
        }.buttonStyle(PillStyle()).help("Add a zoom at the playhead")
        Image(systemName: "minus.magnifyingglass").font(.system(size: 11)).foregroundStyle(
          .secondary)
        Slider(value: $stretch, in: 1...20).frame(width: 90).controlSize(.mini).labelsHidden()
          .accessibilityLabel("Timeline scale")
      }.padding(.horizontal, 14)
      GeometryReader { geo in
        let inner = max(100, geo.size.width - 28)
        let unit = inner * stretch / max(0.1, p.duration)
        let marks = Self.lanes(p.marks ?? [])
        let markRows = (marks.map(\.1).max() ?? -1) + 1
        let layers = p.layers ?? []
        let rows = layerRows(layers)
        let captionY = 104.0 + Double(markRows) * 26
        let layerY = captionY + ((p.captions ?? []).isEmpty ? 0 : 26)
        ScrollView([.horizontal, .vertical]) {
          ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle()).onTapGesture(coordinateSpace: .local) { pt in
              ed.selection = nil
              ed.seek(pt.x / unit)
            }
            ruler(unit, inner * stretch)
            let offsets = p.clips.reduce(into: [0.0]) { $0.append($0.last! + $1.played / p.speed) }
            ForEach(Array(p.clips.enumerated()), id: \.offset) { i, clip in
              let k = (clip.rate ?? 1) * p.speed
              let width = clip.played / p.speed * unit
              ClipBar(
                clip: clip, width: width - 1.5, selected: ed.selection == .clip(i), strip: strip,
                changed: { a, b in
                  ed.trimClip(i, start: clip.start + a / unit * k, end: clip.end + b / unit * k)
                },
                tapped: { x in
                  ed.selection = .clip(i)
                  ed.player.pause()
                  ed.seek(offsets[i] + x / unit)
                }
              ).frame(height: 50).offset(x: offsets[i] * unit, y: 22)
            }
            ForEach(p.zooms ?? []) { z in
              bars(
                z.start, z.end, unit, 77, 23, Color(red: 0.25, green: 0.5, blue: 1),
                z.follow ? "Follow cursor" : Unit.times.text(z.scale ?? p.zoom),
                "plus.magnifyingglass", .zoom(z.id)
              ) { ed.setZoom(z.id, start: $0, end: $1) }
            }
            ForEach(marks, id: \.0.id) { m, lane in
              bars(
                m.start, m.end, unit, 103 + Double(lane) * 26, 23, .orange,
                m.text.isEmpty ? m.kind.label : m.text, m.kind.symbol, .mark(m.id)
              ) { a, b in
                ed.setMark(m.id) {
                  $0.start = a
                  $0.end = b
                }
              }
            }
            ForEach(p.captions ?? []) { c in
              bars(
                c.start, c.end, unit, captionY, 23, .mint.opacity(0.8), c.text, "captions.bubble",
                .caption(c.id)
              ) { a, b in
                ed.setCaption(c.id) {
                  $0.start = a
                  $0.end = b
                }
              }
            }
            ForEach(Array(layers.enumerated()), id: \.element.id) { i, l in
              let length = l.length ?? 0
              bars(
                l.start, l.start + length, unit, layerY + Double(rows[i]) * 26, 23,
                l.video ? .pink : .green,
                l.name ?? (l.video ? "Camera" : "Microphone"), l.video ? "video" : "waveform",
                .layer(l.id)
              ) { a, b in
                ed.setLayer(l.id) { x in
                  let head = a - l.start
                  if abs(head - (b - l.start - length)) < 0.001 {
                    x.start = a
                  } else {
                    // Trimming the left edge keeps the media in sync.
                    let cut = max(-l.trim, head)
                    x.start = l.start + cut
                    x.trim = l.trim + cut
                    x.length = b - x.start
                  }
                }
              }
            }
            Needle(head: ed.head, unit: unit)
          }.frame(
            width: inner * stretch,
            height: max(geo.size.height - 4, layerY + Double((rows.max() ?? -1) + 1) * 26 + 6)
          ).padding(.horizontal, 14)
        }.scrollIndicators(stretch > 1 ? .visible : .hidden)
      }
    }.padding(.top, 10)
      .task(id: p.path + p.voices.map(\.path).joined()) { await strip.load(p, ed.sourceDuration) }
  }
}
