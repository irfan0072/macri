import SwiftUI
import UniformTypeIdentifiers

extension Panel {
  var symbol: String {
    switch self {
    case .style: "photo.artframe"
    case .zoom: "plus.magnifyingglass"
    case .draw: "pencil.tip.crop.circle"
    case .camera: "person.crop.circle"
    case .captions: "captions.bubble"
    case .audio: "speaker.wave.2"
    case .adjust: "slider.horizontal.3"
    }
  }
  var label: String {
    switch self {
    case .style: "Style"
    case .zoom: "Zoom"
    case .draw: "Draw"
    case .camera: "Camera"
    case .captions: "Captions"
    case .audio: "Audio"
    case .adjust: "Adjust"
    }
  }
}
struct Look: Codable, Equatable, Identifiable {
  var id = UUID()
  var name: String
  var background: Int
  var colors: [Int]?
  var wallpaper: String?
  var padding: Double
  var radius: Double
  var shadow: Double?
  func matches(_ p: Project) -> Bool {
    p.background == background && p.colors == colors && p.wallpaper == wallpaper
      && abs(p.padding - padding) < 0.001 && abs(p.radius - radius) < 0.001
      && abs((p.shadow ?? 0.5) - (shadow ?? 0.5)) < 0.001
  }
  func apply(_ p: inout Project) {
    p.background = background
    p.colors = colors
    p.wallpaper = wallpaper
    p.padding = padding
    p.radius = radius
    p.shadow = shadow
  }
  static let builtIn = [
    Look(name: "Clean", background: 5, padding: 0, radius: 0, shadow: 0),
    Look(name: "Studio", background: 0, padding: 0.055, radius: 0.025, shadow: 0.5),
    Look(name: "Ocean", background: 6, padding: 0.08, radius: 0.03, shadow: 0.6),
    Look(name: "Paper", background: 4, padding: 0.1, radius: 0.02, shadow: 0.35),
    Look(name: "Night", background: 3, padding: 0.06, radius: 0.025, shadow: 0.7),
  ]
  static var custom: [Look] {
    get {
      UserDefaults.standard.data(forKey: "looks").flatMap {
        try? JSONDecoder().decode([Look].self, from: $0)
      } ?? []
    }
    set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "looks") }
  }
}
/// A small still of the footage with a draggable focus point.
struct FocusPad: View {
  let path: String
  let time: Double
  @Binding var x: Double
  @Binding var y: Double
  @State private var image: NSImage?
  var body: some View {
    ZStack {
      if let image {
        Image(nsImage: image).resizable().scaledToFit().overlay {
          GeometryReader { geo in
            Circle().stroke(.white, lineWidth: 2.5).background(Circle().fill(accent.opacity(0.5)))
              .frame(width: 22, height: 22).shadow(radius: 3)
              .position(x: x * geo.size.width, y: y * geo.size.height)
            Color.clear.contentShape(Rectangle()).gesture(
              DragGesture(minimumDistance: 0).onChanged { g in
                x = min(1, max(0, g.location.x / geo.size.width))
                y = min(1, max(0, g.location.y / geo.size.height))
              })
          }
        }.clipShape(RoundedRectangle(cornerRadius: 8))
      } else {
        RoundedRectangle(cornerRadius: 8).fill(Theme.raised).aspectRatio(16 / 9, contentMode: .fit)
      }
    }.task(id: "\(path) \(time)") { image = await still(path, time, 520) }
      .accessibilityLabel("Zoom focus point")
  }
}

struct Inspector: View {
  @ObservedObject var ed: Editor
  let p: Project
  @State private var cropping = false
  @Namespace private var rail
  @State private var ready = [String]()
  private func languageName(_ id: String) -> String {
    Locale.current.localizedString(forIdentifier: id) ?? id
  }
  @State private var looks = Look.custom
  @AppStorage("language") private var language = Locale.preferredLanguages.first ?? "en-US"

  private func bind<T>(_ key: WritableKeyPath<Project, T>) -> Binding<T> {
    Binding(get: { (ed.project ?? p)[keyPath: key] }, set: { v in ed.edit { $0[keyPath: key] = v } })
  }
  private func bind<T>(_ key: WritableKeyPath<Project, T?>, _ fallback: T) -> Binding<T> {
    Binding(
      get: { (ed.project ?? p)[keyPath: key] ?? fallback },
      set: { v in ed.edit { $0[keyPath: key] = v } })
  }
  private func mark<T>(_ m: Mark, _ key: WritableKeyPath<Mark, T>) -> Binding<T> {
    Binding(
      get: { (ed.project?.marks?.first { $0.id == m.id } ?? m)[keyPath: key] },
      set: { v in ed.setMark(m.id) { $0[keyPath: key] = v } })
  }
  private func layer<T>(_ l: Layer, _ key: WritableKeyPath<Layer, T>) -> Binding<T> {
    Binding(
      get: { (ed.project?.layers?.first { $0.id == l.id } ?? l)[keyPath: key] },
      set: { v in ed.setLayer(l.id) { $0[keyPath: key] = v } })
  }
  private func zoom<T>(_ z: Zoom, _ key: WritableKeyPath<Zoom, T>) -> Binding<T> {
    Binding(
      get: { (ed.project?.zooms?.first { $0.id == z.id } ?? z)[keyPath: key] },
      set: { v in
        ed.edit { p in
          if let i = p.zooms?.firstIndex(where: { $0.id == z.id }) { p.zooms?[i][keyPath: key] = v }
        }
      })
  }
  private func gradient(_ c: [Int]) -> LinearGradient {
    LinearGradient(
      colors: c.map(hexColor), startPoint: .topLeading, endPoint: .bottomTrailing)
  }
  private func pickImage(_ use: (String) -> Void) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image]
    if panel.runModal() == .OK, let url = panel.url { use(url.path) }
  }

  // MARK: Style

  private func quick(
    _ symbol: String, _ name: String, _ hint: String, done: Bool = false,
    _ action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 7) {
        Image(systemName: done ? "checkmark.circle.fill" : symbol).foregroundStyle(
          done ? .green : accent
        ).frame(width: 17)
        Text(name).font(.system(size: 12, weight: .medium)).fixedSize()
        Spacer(minLength: 0)
      }.padding(.horizontal, -4)
    }.buttonStyle(PillStyle()).help(hint)
  }
  private var hasSound: Bool { ed.sourceTracks > 0 || (p.layers ?? []).contains { !$0.video } }
  @ViewBuilder private var style: some View {
    Card(title: "Quick polish") {
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
        quick(
          "plus.magnifyingglass", "Auto zoom",
          p.points.isEmpty ? "Needs a recording with clicks" : "Zoom in where you clicked",
          done: !(p.zooms ?? []).isEmpty, ed.detectZooms
        ).disabled(p.points.isEmpty)
        quick("waveform.badge.minus", "Cut pauses", "Remove silent parts", ed.removeSilence)
          .disabled(ed.working || !hasSound)
        quick("wand.and.stars", "Clean voice", "Reduce background noise") { ed.enhance() }
          .disabled(ed.working || !hasSound)
        quick(
          "captions.bubble", "Captions", "Turn speech into text", done: !(p.captions ?? []).isEmpty
        ) { ed.panel = .captions }
      }
    }
    Card(title: "Looks") {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
        ForEach(Look.builtIn + looks) { look in
          Button {
            ed.edit { look.apply(&$0) }
          } label: {
            VStack(spacing: 4) {
              gradient(look.colors ?? palettes[min(look.background, palettes.count - 1)])
                .frame(height: 40).overlay {
                  RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.85))
                    .padding(4 + look.padding * 70)
                }.clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(
                  RoundedRectangle(cornerRadius: 7).stroke(
                    look.matches(p) ? .white : .white.opacity(0.12), lineWidth: 1.5))
              Text(look.name).font(.system(size: 11)).lineLimit(1)
            }
          }.buttonStyle(.plain).contextMenu {
            if looks.contains(look) {
              Button("Delete look") {
                looks.removeAll { $0.id == look.id }
                Look.custom = looks
              }
            }
          }
        }
        Button {
          looks.append(
            Look(
              name: "My look \(looks.count + 1)", background: p.background, colors: p.colors,
              wallpaper: p.wallpaper, padding: p.padding, radius: p.radius, shadow: p.shadow))
          Look.custom = looks
        } label: {
          VStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 7).stroke(
              .white.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4])
            ).frame(height: 40).overlay(Image(systemName: "plus"))
            Text("Save this").font(.system(size: 11))
          }.contentShape(Rectangle())
        }.buttonStyle(.plain)
      }
    }
    Card(title: "Background") {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
        ForEach(palettes.indices, id: \.self) { i in
          Button {
            ed.edit {
              $0.background = i
              $0.colors = nil
              $0.wallpaper = nil
            }
          } label: {
            gradient(palettes[i]).aspectRatio(1, contentMode: .fit)
              .clipShape(RoundedRectangle(cornerRadius: 8))
              .overlay(
                RoundedRectangle(cornerRadius: 8).stroke(
                  p.background == i && p.colors == nil && p.wallpaper == nil
                    ? .white : .white.opacity(0.12), lineWidth: 1.5))
          }.buttonStyle(.plain).accessibilityLabel("Background \(i + 1)")
        }
      }
      HStack {
        ForEach(0..<2, id: \.self) { i in
          ColorPicker(
            i == 0 ? "From" : "To",
            selection: Binding(
              get: { hexColor((p.colors ?? palettes[p.background])[i]) },
              set: { c in
                ed.edit {
                  var pair = $0.colors ?? palettes[$0.background]
                  pair[i] = hexValue(c)
                  $0.colors = pair
                  $0.wallpaper = nil
                }
              }), supportsOpacity: false
          ).fixedSize()
        }
        Spacer()
      }.font(.system(size: 12))
      Button("Use an image…") { pickImage { path in ed.edit { $0.wallpaper = path } } }
        .buttonStyle(PillStyle(active: p.wallpaper != nil))
    }
    Card(title: "Frame", folds: false) {
      Picker("Shape", selection: bind(\.ratio)) {
        Text("Original").tag(0)
        Text("Wide 16:9").tag(1)
        Text("Vertical 9:16").tag(2)
        Text("Square").tag(3)
        Text("Classic 4:3").tag(4)
      }.font(.system(size: 12))
      Dial(name: "Padding", value: bind(\.padding), range: 0...0.29)
      Dial(name: "Rounded corners", value: bind(\.radius), range: 0...0.16)
      Dial(name: "Shadow", value: bind(\.shadow, 0.5), range: 0...1)
      Button {
        cropping = true
      } label: {
        Label(p.crop == nil ? "Crop…" : "Edit crop…", systemImage: "crop")
      }.buttonStyle(PillStyle(active: p.crop != nil))
    }
    Card(title: "Logo", folds: true) {
      if p.logo != nil {
        Dial(
          name: "Size",
          value: Binding(
            get: { p.logo?.size ?? 0.1 }, set: { v in ed.edit { $0.logo?.size = v } }),
          range: 0.03...0.4)
        Dial(
          name: "Opacity",
          value: Binding(
            get: { p.logo?.opacity ?? 1 }, set: { v in ed.edit { $0.logo?.opacity = v } }),
          range: 0.1...1)
        HStack {
          corners(p.logo?.x ?? 0, p.logo?.y ?? 0) { x, y in
            ed.edit {
              $0.logo?.x = x
              $0.logo?.y = y
            }
          }
          Spacer()
          Button("Remove") { ed.edit { $0.logo = nil } }.buttonStyle(PillStyle())
        }
      } else {
        Button("Add logo…") { pickImage { path in ed.edit { $0.logo = Logo(path: path) } } }
          .buttonStyle(PillStyle())
      }
    }
  }
  private func corners(_ x: Double, _ y: Double, _ set: @escaping (Double, Double) -> Void)
    -> some View
  {
    HStack(spacing: 4) {
      ForEach(
        [
          (0.03, 0.03, "arrow.up.left", "Top left"), (0.97, 0.03, "arrow.up.right", "Top right"),
          (0.03, 0.97, "arrow.down.left", "Bottom left"),
          (0.97, 0.97, "arrow.down.right", "Bottom right"),
        ], id: \.3
      ) { c in
        Button {
          set(c.0, c.1)
        } label: {
          Image(systemName: c.2)
        }.buttonStyle(IconStyle(active: abs(x - c.0) < 0.05 && abs(y - c.1) < 0.08, size: 28))
          .help(c.3).accessibilityLabel(c.3)
      }
    }
  }

  // MARK: Zoom

  @ViewBuilder private var zooms: some View {
    if case .zoom(let id) = ed.selection, let z = p.zooms?.first(where: { $0.id == id }) {
      Card(title: "Selected zoom") {
        Toggle("Follow the cursor", isOn: zoom(z, \.follow)).disabled((p.cursor ?? []).isEmpty)
          .font(.system(size: 12))
        if !z.follow {
          FocusPad(
            path: p.path, time: (z.start + z.end) / 2,
            x: Binding(
              get: { z.x },
              set: { v in ed.edit { p in p.zooms?.set(id) { $0.x = v } } }),
            y: Binding(
              get: { z.y },
              set: { v in ed.edit { p in p.zooms?.set(id) { $0.y = v } } }))
          Text("Drag the dot to choose what to show.").font(.system(size: 11)).foregroundStyle(
            .secondary)
        }
        Dial(
          name: "Zoom level",
          value: Binding(
            get: { z.scale ?? p.zoom }, set: { v in ed.edit { p in p.zooms?.set(id) { $0.scale = v } } }),
          range: 1...5, unit: .times)
        Button("Delete zoom", action: ed.deleteSelection).buttonStyle(PillStyle())
      }
    }
    Card(title: "All zooms") {
      Dial(name: "Default level", value: bind(\.zoom), range: 1...4, unit: .times)
      HStack {
        Button("Add at playhead") { ed.addZoom() }.buttonStyle(PillStyle())
        Button("Auto zoom", action: ed.detectZooms).buttonStyle(PillStyle()).disabled(
          p.points.isEmpty
        ).help("Create zooms from recorded clicks")
      }
      if !(p.zooms ?? []).isEmpty {
        Button("Remove all") {
          ed.selection = nil
          ed.edit { $0.zooms = [] }
        }.buttonStyle(PillStyle())
      }
    }
    Card(title: "Cursor") {
      Toggle("Highlight clicks", isOn: bind(\.highlight)).font(.system(size: 12))
      if (p.cursor ?? []).isEmpty {
        Text("Turn on Smooth cursor before recording to resize or hide the cursor here.").font(
          .system(size: 11)
        ).foregroundStyle(.secondary)
      } else {
        Dial(name: "Size", value: bind(\.cursorScale, 1), range: 0...4, unit: .times)
        Dial(name: "Smoothing", value: bind(\.smoothing, 0.5), range: 0...1)
        Toggle("Hide when still", isOn: bind(\.hideIdleCursor, false)).font(.system(size: 12))
      }
    }
  }

  // MARK: Draw

  @ViewBuilder private var draw: some View {
    Card(title: "Tools") {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
        ForEach(Mark.Kind.allCases, id: \.self) { kind in
          Button {
            ed.selection = nil
            ed.tool = ed.tool == kind ? nil : kind
          } label: {
            Image(systemName: kind.symbol)
          }.buttonStyle(IconStyle(active: ed.tool == kind, size: 40)).help(kind.label)
            .accessibilityLabel(kind.label)
        }
      }
      Text(ed.tool == nil ? "Choose a tool, then draw on the video." : "Now draw on the video.")
        .font(.system(size: 11)).foregroundStyle(.secondary)
      Swatches(value: $ed.color)
      Dial(name: "Thickness", value: $ed.width, range: 0.002...0.03, unit: .points)
    }
    if case .mark(let id) = ed.selection, let m = p.marks?.first(where: { $0.id == id }) {
      Card(title: m.kind.label) {
        if m.kind.isPoint {
          TextField("Text", text: mark(m, \.text), axis: .vertical).textFieldStyle(.roundedBorder)
            .lineLimit(1...4)
        }
        if !m.kind.isRegion {
          Swatches(value: mark(m, \.color))
          Dial(
            name: m.kind.isPoint ? "Size" : "Thickness", value: mark(m, \.width),
            range: 0.002...0.03, unit: .points)
        }
        HStack {
          Button("Duplicate", action: ed.duplicateSelection).buttonStyle(PillStyle())
          Button("Delete", action: ed.deleteSelection).buttonStyle(PillStyle())
        }
        Text("Drag its orange bar in the timeline to change when it shows.").font(.system(size: 11))
          .foregroundStyle(.secondary)
      }
    }
    if !(p.marks ?? []).isEmpty {
      Button("Remove all drawings") {
        ed.selection = nil
        ed.edit { $0.marks = [] }
      }.buttonStyle(PillStyle())
    }
  }

  // MARK: Camera

  @ViewBuilder private var camera: some View {
    let videos = (p.layers ?? []).filter(\.video)
    ForEach(videos) { l in
      Card(title: l.name ?? "Camera") {
        Text("Drag the camera on the video to move it.").font(.system(size: 11)).foregroundStyle(
          .secondary)
        corners(l.x, l.y) { x, y in
          ed.setLayer(l.id) {
            $0.x = x
            $0.y = y
          }
        }
        Dial(name: "Size", value: layer(l, \.size), range: 0.08...1)
        Picker(
          "Shape",
          selection: Binding(
            get: { l.wide == true ? 2 : l.round ? 0 : 1 },
            set: { v in
              ed.setLayer(l.id) {
                $0.round = v == 0
                $0.wide = v == 2
              }
            })
        ) {
          Text("Circle").tag(0)
          Text("Square").tag(1)
          Text("Full").tag(2)
        }.pickerStyle(.segmented).labelsHidden()
        HStack {
          Toggle(
            "Mirror",
            isOn: Binding(
              get: { l.mirror ?? false }, set: { v in ed.setLayer(l.id) { $0.mirror = v } }))
          Toggle(
            "Border",
            isOn: Binding(
              get: { l.border ?? false }, set: { v in ed.setLayer(l.id) { $0.border = v } }))
          Spacer()
          Button("Remove") {
            ed.selection = .layer(l.id)
            ed.deleteSelection()
          }.buttonStyle(PillStyle())
        }.font(.system(size: 12))
      }
    }
    if videos.isEmpty {
      Text("Turn on Camera before recording, or add a video to show on top.").font(
        .system(size: 12)
      ).foregroundStyle(.secondary)
    }
    Button("Add video overlay…") { ed.addLayer(video: true) }.buttonStyle(PillStyle())
  }

  // MARK: Captions

  @ViewBuilder private var captions: some View {
    Card(title: "Automatic captions") {
      Picker("Language", selection: $language) {
        ForEach(ready, id: \.self) { Text(languageName($0)).tag($0) }
        Divider()
        ForEach(Transcriber.languages.filter { !ready.contains($0) }, id: \.self) {
          Text(languageName($0) + " (needs Dictation)").tag($0)
        }
      }.task {
        ready = await Task.detached { Transcriber.ready }.value
        if !Transcriber.languages.contains(language) { language = ready.first ?? "en-US" }
      }.font(.system(size: 12))
      Button("Create captions") { ed.transcribe(language) }.buttonStyle(PillStyle(fill: accent))
        .disabled(ed.working)
      Text(
        "Runs on this Mac and replaces the captions below. For other languages, such as Bangla, type captions or import an SRT file."
      ).font(.system(size: 11)).foregroundStyle(.secondary)
    }
    Card(title: "Title", folds: true) {
      TextField("Shown at the start", text: bind(\.title)).textFieldStyle(.roundedBorder)
      if !p.title.isEmpty {
        Dial(
          name: "Show for", value: bind(\.titleSeconds), range: 0...max(1, min(20, p.duration)),
          unit: .seconds)
      }
    }
    Card(title: "Captions") {
      if !(p.captions ?? []).isEmpty {
        Dial(name: "Text size", value: bind(\.captionSize, 1), range: 0.5...2, unit: .times)
        Toggle("Show at the top", isOn: bind(\.captionTop, false)).font(.system(size: 12))
      }
      LazyVStack(spacing: 6) {
        ForEach(p.captions ?? []) { c in
          HStack(spacing: 6) {
            Button {
              ed.selection = .caption(c.id)
              if let s = p.placed(c.start, c.end).first { ed.seek(s.start + 0.05) }
            } label: {
              Text(shortTime(c.start)).monospacedDigit().font(.system(size: 11)).frame(width: 34)
            }.buttonStyle(.plain).foregroundStyle(
              ed.selection == .caption(c.id) ? accent : .secondary)
            TextField(
              "Text",
              text: Binding(
                get: { ed.project?.captions?.first { $0.id == c.id }?.text ?? c.text },
                set: { v in ed.setCaption(c.id) { $0.text = v } })
            ).textFieldStyle(.roundedBorder)
            Button {
              ed.selection = nil
              ed.edit { $0.captions?.removeAll { $0.id == c.id } }
            } label: {
              Image(systemName: "xmark")
            }.buttonStyle(IconStyle(size: 20)).accessibilityLabel("Delete caption")
          }
        }
      }
      HStack {
        Button("Add", action: ed.addCaption).buttonStyle(PillStyle())
        Button("Import…", action: ed.openSRT).buttonStyle(PillStyle())
        Button("Save SRT…", action: ed.saveSRT).buttonStyle(PillStyle()).disabled(
          (p.captions ?? []).isEmpty)
      }
    }
    if !(p.keys ?? []).isEmpty {
      Toggle("Show keyboard shortcuts", isOn: bind(\.showKeys, true)).font(.system(size: 12))
    }
  }

  // MARK: Audio

  @ViewBuilder private var audio: some View {
    let sounds = (p.layers ?? []).filter { !$0.video }
    Card(title: "Voice") {
      Button {
        ed.enhance()
      } label: {
        Label("Reduce background noise", systemImage: "wand.and.stars")
      }.buttonStyle(PillStyle(fill: accent)).disabled(
        ed.working || (ed.sourceTracks == 0 && sounds.isEmpty))
      Button {
        ed.removeSilence()
      } label: {
        Label("Remove pauses", systemImage: "waveform.badge.minus")
      }.buttonStyle(PillStyle()).disabled(
        ed.working || (ed.sourceTracks == 0 && sounds.isEmpty))
    }
    Card(title: "Volume") {
      if ed.sourceTracks > 0 {
        Dial(name: "Recording", value: bind(\.volume), range: 0...1)
      }
      ForEach(sounds) { l in
        HStack(alignment: .bottom) {
          Dial(name: l.name ?? "Microphone", value: layer(l, \.gain), range: 0...1.5)
          Button {
            ed.selection = .layer(l.id)
            ed.deleteSelection()
          } label: {
            Image(systemName: "xmark")
          }.buttonStyle(IconStyle(size: 20)).accessibilityLabel("Remove audio")
        }
      }
      if ed.sourceTracks == 0 && sounds.isEmpty {
        Text("This video has no sound.").font(.system(size: 12)).foregroundStyle(.secondary)
      }
      Button("Add music or audio…") { ed.addLayer(video: false) }.buttonStyle(PillStyle())
    }
  }

  // MARK: Adjust

  @ViewBuilder private var adjust: some View {
    Card(title: "Speed") {
      Picker("Whole video", selection: bind(\.speed)) {
        ForEach([0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4], id: \.self) {
          Text(String(format: "%g×", $0)).tag($0)
        }
      }.font(.system(size: 12))
      Text("To change one part, split the timeline and select a clip.").font(.system(size: 11))
        .foregroundStyle(.secondary)
    }
    Card(title: "Color", folds: false) {
      Dial(name: "Brightness", value: bind(\.brightness), range: -0.5...0.5)
      Dial(name: "Contrast", value: bind(\.contrast), range: 0.5...2)
      Dial(name: "Saturation", value: bind(\.saturation), range: 0...2)
      Button("Reset") {
        ed.edit {
          $0.brightness = 0
          $0.contrast = 1
          $0.saturation = 1
        }
      }.buttonStyle(PillStyle())
    }
    if p.cover {
      Card(title: "Black cover") {
        Toggle("Cover a fixed area", isOn: bind(\.cover)).font(.system(size: 12))
        Dial(name: "Left", value: bind(\.left), range: 0...0.98)
        Dial(name: "Top", value: bind(\.top), range: 0...0.98)
        Dial(name: "Width", value: bind(\.width), range: 0.01...1)
        Dial(name: "Height", value: bind(\.height), range: 0.01...1)
      }
    }
  }

  var body: some View {
    HStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          switch ed.panel {
          case .style: style
          case .zoom: zooms
          case .draw: draw
          case .camera: camera
          case .captions: captions
          case .audio: audio
          case .adjust: adjust
          }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
      }.frame(width: 288).scrollIndicators(.never)
      Rectangle().fill(.white.opacity(0.08)).frame(width: 1).padding(.vertical, 14)
      VStack(spacing: 4) {
        ForEach(Panel.allCases, id: \.self) { panel in
          Button {
            withAnimation(.snappy(duration: 0.18)) { ed.panel = panel }
            if panel != .draw { ed.tool = nil }
          } label: {
            VStack(spacing: 3) {
              Image(systemName: panel.symbol).font(.system(size: 17)).frame(height: 21)
              Text(panel.label).font(.system(size: 10, weight: .medium))
            }.frame(width: 60, height: 50)
              .foregroundStyle(ed.panel == panel ? .white : .secondary)
              .background {
                if ed.panel == panel {
                  RoundedRectangle(cornerRadius: 13, style: .continuous).fill(accent.opacity(0.7))
                    .matchedGeometryEffect(id: "panel", in: rail)
                }
              }.contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityAddTraits(ed.panel == panel ? .isSelected : [])
        }
        Spacer()
      }.padding(7).tourStop("tools")
    }.pane().clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).toggleStyle(.checkbox)
      .sheet(isPresented: $cropping) { CropSheet(ed: ed) }
  }
}
extension Array where Element: Identifiable {
  mutating func set(_ id: Element.ID, _ update: (inout Element) -> Void) {
    if let i = firstIndex(where: { $0.id == id }) { update(&self[i]) }
  }
}
