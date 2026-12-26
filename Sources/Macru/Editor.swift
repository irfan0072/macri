import AVKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// Playback time lives apart from the editor so 20 updates a second only redraw the playhead.
@MainActor final class Playhead: ObservableObject {
  @Published var time = 0.0
}
enum Selection: Equatable {
  case clip(Int)
  case zoom(UUID)
  case mark(UUID)
  case caption(UUID)
  case layer(UUID)
}
enum Panel: Int, CaseIterable {
  case style, zoom, draw, camera, captions, audio, adjust
}
struct ExportOptions: Equatable {
  var gif = false
  var hevc = false
  var limit = 1920
  var fps = 30
}

@MainActor final class Editor: ObservableObject {
  static let support = URL.applicationSupportDirectory.appending(path: "Macru")
  @Published private(set) var project: Project?
  /// Every edit is written here automatically.
  private(set) var file: URL?
  @Published var selection: Selection?
  @Published var panel = Panel.style
  @Published var tool: Mark.Kind?
  @Published var color = 0xff3b30
  @Published var width = 0.007
  @Published var playing = false
  @Published var error: String?
  @Published var notice: String?
  @Published var progress: Float?
  @Published var work: String?
  @Published var workFraction = 0.0
  @Published private(set) var undo = [Project]()
  @Published private(set) var redo = [Project]()
  @Published var options = ExportOptions()
  @Published var saved: URL?
  @Published private(set) var stage = Stage()
  @Published private(set) var sourceDuration = 0.0
  @Published private(set) var sourceTracks = 0
  let head = Playhead()
  let player = AVPlayer()
  private(set) var path = ZoomPath([], level: 1, cursor: [])
  private var refreshing = false
  private var rebuild = false
  private var revision = 0
  private var observer: Any?
  private var status: AnyCancellable?
  private var session: AVAssetExportSession?
  private var previous: Project?
  private var settle: Task<Void, Never>?
  private var gifTask: Task<Void, Never>?
  private var job: Task<Void, Never>?
  private var pendingSave: DispatchWorkItem?
  private let saveQueue = DispatchQueue(label: "org.macru.save")
  private let speech = Transcriber()
  var time: Double {
    get { head.time }
    set { head.time = newValue }
  }

  init() {
    // The periodic observer stops with the video, so it cannot report the end by itself.
    status = player.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink {
      [weak self] state in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.playing = state != .paused
        if state == .paused, let end = self.project?.duration, end - self.time < 0.12 {
          self.time = end
        }
      }
    }
    observer = player.addPeriodicTimeObserver(forInterval: stamp(0.05), queue: .main) {
      [weak self] t in
      MainActor.assumeIsolated {
        guard let self else { return }
        if self.player.rate != 0, t.seconds.isFinite { self.time = min(t.seconds, self.project?.duration ?? 0) }
        if let e = self.player.currentItem?.error {
          self.error = e.localizedDescription
          self.player.replaceCurrentItem(with: nil)
        }
      }
    }
  }

  // MARK: Saving

  private func store(_ project: Project) {
    pendingSave?.cancel()
    guard let destination = file else { return }
    let save = DispatchWorkItem { [weak self] in
      do { try Editor.write(project, to: destination) } catch {
        let text = error.localizedDescription
        DispatchQueue.main.async { self?.error = "Autosave failed. " + text }
      }
    }
    pendingSave = save
    saveQueue.asyncAfter(deadline: .now() + 0.35, execute: save)
  }
  nonisolated static func write(_ project: Project, to url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(project).write(to: url, options: .atomic)
  }
  func flush() {
    guard let project, let file else { return }
    pendingSave?.cancel()
    saveQueue.sync {
      do { try Editor.write(project, to: file) } catch { self.error = error.localizedDescription }
    }
  }
  func close() {
    flush()
    cancelWork()
    player.replaceCurrentItem(with: nil)
    project = nil
    file = nil
    selection = nil
    tool = nil
    saved = nil
  }

  // MARK: Loading

  static func read(_ url: URL) throws -> Project {
    let near = url.deletingLastPathComponent()
    func locate(_ path: String) -> String {
      FileManager.default.fileExists(atPath: path)
        ? path : near.appending(path: URL(fileURLWithPath: path).lastPathComponent).path
    }
    var p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: url))
    p.path = locate(p.path)
    if let layers = p.layers {
      p.layers = layers.map {
        var l = $0
        l.path = locate(l.path)
        return l
      }
    }
    p.wallpaper = p.wallpaper.map(locate)
    if var logo = p.logo {
      logo.path = locate(logo.path)
      p.logo = logo
    }
    if p.zooms == nil { p.zooms = autoZooms(p.points) }
    return p
  }
  func load(
    _ url: URL, points: [Focus] = [], cursor: [Focus] = [], layers: [Layer] = [],
    segmentStarts: [Double] = []
  ) {
    if project != nil { flush() }
    do {
      var p: Project
      let destination: URL
      if url.pathExtension.lowercased() == "macru" {
        p = try Editor.read(url)
        guard FileManager.default.fileExists(atPath: p.path) else {
          throw Problem(
            "The movie for this project is missing: "
              + URL(fileURLWithPath: p.path).lastPathComponent
              + ". Put it in the same folder as the project and try again.")
        }
        destination = url
      } else {
        let duration = AVURLAsset(url: url).duration.seconds
        p = Project(
          path: url.path, clips: [Span(start: 0, end: duration)], points: points,
          segmentStarts: segmentStarts, layers: layers, cursor: cursor)
        p.zooms = autoZooms(points, limit: duration)
        let stem = url.deletingPathExtension().lastPathComponent
        p.name = stem
        destination = Editor.support.appending(
          path: "Projects/\(stem)-\(UUID().uuidString.prefix(8)).macru")
      }
      let render = try Render(p, limit: 1440)
      let asset = AVURLAsset(url: URL(fileURLWithPath: p.path))
      sourceDuration = asset.duration.seconds
      sourceTracks = asset.tracks(withMediaType: .audio).count
      cancelWork()
      file = destination
      revision += 1
      settle?.cancel()
      project = p
      previous = p
      undo = []
      redo = []
      selection = nil
      tool = nil
      time = 0
      saved = nil
      install(render, at: 0)
      store(p)
    } catch { self.error = error.localizedDescription }
  }
  private func install(_ render: Render, at: Double) {
    let item = AVPlayerItem(asset: render.asset)
    item.videoComposition = render.video
    item.audioMix = render.mix
    item.audioTimePitchAlgorithm = .spectral
    player.pause()
    player.replaceCurrentItem(with: item)
    stage = render.stage
    path = render.zoom
    seek(at)
  }

  // MARK: Editing

  func edit(_ update: (inout Project) -> Void) {
    guard var p = project else { return }
    update(&p)
    change(p)
  }
  func change(_ new: Project, history: Bool = true) {
    guard let old = project, old != new else { return }
    if history {
      if let previous {
        undo.append(previous)
        self.previous = nil
      }
      if undo.count > 80 { undo.removeFirst() }
      if !redo.isEmpty { redo = [] }
    } else {
      previous = new
    }
    // A new composition is only needed when the footage layout changes.
    func media(_ p: Project) -> [Layer] {
      (p.layers ?? []).map { l in
        Layer(
          id: l.id, path: l.path, video: l.video, start: l.start, trim: l.trim, length: l.length)
      }
    }
    if old.clips != new.clips || old.speed != new.speed || old.path != new.path
      || media(old) != media(new)
    {
      rebuild = true
    }
    // Changes in one gesture share an undo step.
    settle?.cancel()
    settle = Task {
      try? await Task.sleep(for: .milliseconds(250))
      if !Task.isCancelled { previous = project }
    }
    project = new
    if time > new.duration { time = new.duration }
    store(new)
    if rebuild { player.pause() }
    refresh()
  }
  private func refresh() {
    guard !refreshing else { return }
    refreshing = true
    let current = revision
    Task {
      try? await Task.sleep(for: .milliseconds(50))
      refreshing = false
      guard current == revision, let p = project else { return }
      do {
        let render = try Render(p, limit: 1440)
        if rebuild || player.currentItem == nil {
          rebuild = false
          install(render, at: min(time, p.duration))
        } else {
          stage = render.stage
          path = render.zoom
          player.currentItem?.videoComposition = render.video
          player.currentItem?.audioMix = render.mix
          if player.rate == 0 { seek(time) }
        }
      } catch { self.error = error.localizedDescription }
    }
  }
  func back() {
    guard let p = undo.popLast(), let current = project else { return }
    redo.append(current)
    selection = nil
    change(p, history: false)
  }
  func forward() {
    guard let p = redo.popLast(), let current = project else { return }
    undo.append(current)
    selection = nil
    change(p, history: false)
  }
  func seek(_ seconds: Double) {
    let t = min(max(0, seconds), project?.duration ?? 0)
    time = t
    // The exact end has no frame to show.
    let shown = min(t, max(0, (project?.duration ?? 0) - 0.02))
    player.seek(to: stamp(shown), toleranceBefore: .zero, toleranceAfter: .zero)
  }
  func play() {
    guard let project else { return }
    if player.rate != 0 {
      player.pause()
      playing = false
    } else {
      if time >= project.duration - 0.06 { seek(0) }
      tool = nil
      player.play()
      playing = true
    }
  }
  func step(_ seconds: Double) {
    player.pause()
    seek(time + seconds)
  }
  var rawTime: Double { project?.original(time) ?? 0 }
  var camera: Camera {
    guard let p = project, let i = p.clipIndex(at: time) else { return Camera() }
    return path.at(rawTime, rate: (p.clips[i].rate ?? 1) * p.speed)
  }

  func split() {
    guard var p = project, time > 0.05, time < p.duration - 0.05 else { return }
    let clips = p.slice(0, time) + p.slice(time, p.duration)
    guard clips.count == p.clips.count + 1 else { return }
    p.clips = clips
    change(p)
    selection = p.clipIndex(at: time + 0.01).map { .clip($0) }
  }
  func trimClip(_ i: Int, start: Double, end: Double) {
    edit { p in
      guard p.clips.indices.contains(i) else { return }
      let a = min(max(0, start), sourceDuration - 0.1)
      p.clips[i].start = a
      p.clips[i].end = min(sourceDuration, max(a + 0.1, end))
    }
  }
  func moveClip(_ i: Int, by d: Int) {
    guard let p = project, p.clips.indices.contains(i), p.clips.indices.contains(i + d) else {
      return
    }
    edit { $0.clips.swapAt(i, i + d) }
    selection = .clip(i + d)
  }
  func deleteSelection() {
    guard let selection, let p = project else { return }
    switch selection {
    case .clip(let i):
      guard p.clips.indices.contains(i) else { return }
      guard p.clips.count > 1 else {
        notice = "A project needs at least one clip."
        return
      }
      edit { $0.clips.remove(at: i) }
    case .zoom(let id): edit { $0.zooms?.removeAll { $0.id == id } }
    case .mark(let id): edit { $0.marks?.removeAll { $0.id == id } }
    case .caption(let id): edit { $0.captions?.removeAll { $0.id == id } }
    case .layer(let id): edit { $0.layers?.removeAll { $0.id == id } }
    }
    self.selection = nil
  }
  func duplicateSelection() {
    guard case .mark(let id) = selection, var m = project?.marks?.first(where: { $0.id == id })
    else { return }
    m.id = UUID()
    m.points = m.points.map { Focus(t: $0.t, x: $0.x + 0.03, y: $0.y + 0.03) }
    edit { $0.marks = ($0.marks ?? []) + [m] }
    selection = .mark(m.id)
  }

  /// Adds a zoom in the free space around the playhead.
  func addZoom(x: Double = 0.5, y: Double = 0.5) {
    guard let p = project else { return }
    let t = rawTime
    let others = (p.zooms ?? []).sorted { $0.start < $1.start }
    if let hit = others.first(where: { t >= $0.start && t < $0.end }) {
      selection = .zoom(hit.id)
      return
    }
    let next = others.first { $0.start >= t }?.start ?? sourceDuration
    let before = others.last { $0.end <= t }?.end ?? 0
    let end = min(next, t + 3)
    let start = max(before, min(t, end - 1))
    guard end - start >= 0.4 else {
      notice = "Not enough room for a zoom here. Move the playhead."
      return
    }
    let z = Zoom(start: start, end: end, x: x, y: y, follow: false)
    edit { $0.zooms = others + [z] }
    selection = .zoom(z.id)
    panel = .zoom
  }
  /// Moves or resizes a zoom without overlapping its neighbors.
  func setZoom(_ id: UUID, start: Double, end: Double) {
    guard let p = project, let z = p.zooms?.first(where: { $0.id == id }) else { return }
    let others = (p.zooms ?? []).filter { $0.id != id }
    let low = others.filter { $0.end <= z.start + 0.001 }.map(\.end).max() ?? 0
    let high = others.filter { $0.start >= z.end - 0.001 }.map(\.start).min() ?? sourceDuration
    let moved = abs((end - start) - (z.end - z.start)) < 0.001
    var a = start
    var b = end
    if moved {
      let length = min(b - a, high - low)
      a = min(max(low, a), high - length)
      b = a + length
    } else {
      a = min(max(low, a), high)
      b = min(max(low, b), high)
      if b - a < 0.4 {
        if abs(end - z.end) < 0.001 { a = max(low, b - 0.4) } else { b = min(high, a + 0.4) }
      }
    }
    guard b - a >= 0.1 else { return }
    edit { p in
      if let i = p.zooms?.firstIndex(where: { $0.id == id }) {
        p.zooms?[i].start = a
        p.zooms?[i].end = b
      }
    }
  }
  func detectZooms() {
    guard let p = project else { return }
    let zooms = autoZooms(p.points, limit: sourceDuration)
    guard !zooms.isEmpty else {
      notice = "No clicks were recorded, so there is nothing to zoom to. Add a zoom by hand."
      return
    }
    edit { $0.zooms = zooms }
  }

  func addMark(_ kind: Mark.Kind, _ points: [Focus]) {
    guard let p = project else { return }
    let t = min(rawTime, max(0, sourceDuration - 0.5))
    let last = kind.isFreehand ? points.last?.t ?? 0 : 0
    var m = Mark(
      kind: kind, points: points, start: t, end: min(sourceDuration, t + 3.5 + last), color: color,
      width: width)
    if kind == .step {
      m.text = "\((p.marks ?? []).filter { $0.kind == .step }.count + 1)"
    } else if kind == .text {
      m.text = "Text"
    }
    guard m.valid else { return }
    edit { $0.marks = ($0.marks ?? []) + [m] }
    selection = .mark(m.id)
    if !kind.isFreehand { tool = nil }
    // Show the finished drawing instead of its first animation frame.
    if kind.isFreehand { seek(p.placed(t, t + last + 0.05).first?.end ?? time) }
  }
  func setMark(_ id: UUID, _ update: (inout Mark) -> Void) {
    edit { p in
      guard let i = p.marks?.firstIndex(where: { $0.id == id }), var m = p.marks?[i] else { return }
      update(&m)
      m.start = min(max(0, m.start), max(0, sourceDuration - 0.1))
      m.end = min(sourceDuration, max(m.start + 0.1, m.end))
      m.text = String(m.text.prefix(1024))
      if m.valid { p.marks?[i] = m }
    }
  }
  func setLayer(_ id: UUID, _ update: (inout Layer) -> Void) {
    edit { p in
      guard let i = p.layers?.firstIndex(where: { $0.id == id }), var l = p.layers?[i] else {
        return
      }
      update(&l)
      l.start = min(864000, max(0, l.start))
      l.trim = min(864000, max(0, l.trim))
      l.length = l.length.map { min(864000, max(0.05, $0)) }
      p.layers?[i] = l
    }
  }
  func setCaption(_ id: UUID, _ update: (inout Caption) -> Void) {
    edit { p in
      guard let i = p.captions?.firstIndex(where: { $0.id == id }), var c = p.captions?[i] else {
        return
      }
      update(&c)
      c.start = min(max(0, c.start), max(0, sourceDuration - 0.1))
      c.end = min(sourceDuration, max(c.start + 0.1, c.end))
      c.text = String(c.text.prefix(1024))
      p.captions?[i] = c
    }
  }
  func addCaption() {
    let t = min(rawTime, max(0, sourceDuration - 0.5))
    let c = Caption(text: "Caption", start: t, end: min(sourceDuration, t + 2))
    edit { $0.captions = (($0.captions ?? []) + [c]).sorted { $0.start < $1.start } }
    selection = .caption(c.id)
  }
  func addLayer(video: Bool) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = video ? [.movie] : [.audio, .movie]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    addLayer(url, video: video)
  }
  func addLayer(_ url: URL, video: Bool) {
    let asset = AVURLAsset(url: url)
    guard !asset.tracks(withMediaType: video ? .video : .audio).isEmpty else {
      error = video ? "This file has no video." : "This file has no audio."
      return
    }
    var l = Layer(path: url.path, video: video, length: asset.duration.seconds)
    l.name = url.deletingPathExtension().lastPathComponent
    if video {
      l.start = rawTime
    } else {
      // Added audio is usually music, so start it quietly under the voice.
      l.gain = 0.3
      l.fade = 1
    }
    edit { $0.layers = ($0.layers ?? []) + [l] }
    selection = .layer(l.id)
  }

  // MARK: Smart tools

  var working: Bool { job != nil }
  func cancelWork() {
    job?.cancel()
    speech.cancel()
    job = nil
    work = nil
  }
  private func run(_ title: String, _ body: @escaping @MainActor (Project) async throws -> Void) {
    guard job == nil, let p = project else { return }
    player.pause()
    work = title
    workFraction = 0
    let current = revision
    job = Task {
      do {
        try await body(p)
      } catch {
        if !Task.isCancelled, !(error is CancellationError) {
          self.error = error.localizedDescription
        }
      }
      if current == revision, !Task.isCancelled {
        job = nil
        work = nil
      }
    }
  }
  func removeSilence() {
    run("Finding pauses") { p in
      let gaps = try await p.silences()
      try Task.checkCancellation()
      guard let now = self.project else { return }
      let clips = now.removing(gaps)
      let cut = now.duration - clips.reduce(0) { $0 + $1.played } / now.speed
      guard cut > 0.1, !clips.isEmpty else {
        self.notice = "No long pauses found."
        return
      }
      self.edit { $0.clips = clips }
      self.selection = nil
      self.notice = String(format: "Removed %.1f seconds of silence. Undo restores it.", cut)
    }
  }
  func enhance() {
    run("Cleaning up voice") { p in
      var changed = [UUID: String]()
      var added: Layer?
      for v in p.voices {
        let source = URL(fileURLWithPath: v.path)
        let stem = source.lastPathComponent.replacingOccurrences(of: ".mic.m4a", with: "")
          .replacingOccurrences(of: "." + source.pathExtension, with: "")
        if stem.hasSuffix(".clean") { continue }
        let folder = Editor.support.appending(path: "Audio")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appending(path: stem + ".clean.mic.m4a")
        if !FileManager.default.fileExists(atPath: out.path) {
          try await enhanceVoice(source, to: out)
        }
        if v.path == p.path {
          var l = Layer(path: out.path, video: false, length: self.sourceDuration)
          l.name = "Clean voice"
          added = l
        } else {
          changed[v.id] = out.path
        }
      }
      try Task.checkCancellation()
      guard added != nil || !changed.isEmpty else {
        self.notice = "The voice is already cleaned up."
        return
      }
      self.edit { now in
        for i in (now.layers ?? []).indices {
          if let path = changed[now.layers![i].id] { now.layers![i].path = path }
        }
        if let added {
          now.layers = (now.layers ?? []) + [added]
          now.gains = Array(repeating: 0, count: self.sourceTracks)
        }
      }
      self.notice = "Background noise reduced. Undo restores the original."
    }
  }
  func transcribe(_ language: String) {
    run("Writing captions") { p in
      var cues = [Caption]()
      let voices = p.voices
      for (i, v) in voices.enumerated() {
        let starts = v.path == p.path ? p.segmentStarts ?? [] : []
        do {
          for cue in try await self.speech.run(
            URL(fileURLWithPath: v.path), locale: language, segmentStarts: starts,
            progress: { self.workFraction = (Double(i) + $0) / Double(voices.count) })
          {
            let a = max(0, cue.start - v.trim)
            let b = min(v.length ?? .infinity, cue.end - v.trim)
            if b > a { cues.append(Caption(text: cue.text, start: v.start + a, end: v.start + b)) }
          }
        } catch let e as Problem where voices.count > 1 && e.errorDescription == Transcriber.silent {
          // One quiet segment must not discard the others.
          continue
        }
      }
      try Task.checkCancellation()
      guard !cues.isEmpty else { throw Problem(Transcriber.silent) }
      self.edit { $0.captions = cues.sorted { $0.start < $1.start } }
      self.notice = "Added \(cues.count) captions. Check them before sharing."
    }
  }

  // MARK: Files

  func open() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.movie, UTType(filenameExtension: "macru")!]
    if panel.runModal() == .OK, let url = panel.url { load(url) }
  }
  func saveCopy() {
    guard let p = project else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = (p.name ?? "Edit") + ".macru"
    panel.allowedContentTypes = [UTType(filenameExtension: "macru")!]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try Editor.write(p, to: url)
      saved = url
    } catch { self.error = error.localizedDescription }
  }
  func openSRT() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [UTType(filenameExtension: "srt")!]
    if panel.runModal() == .OK, let url = panel.url { loadSRT(url) }
  }
  func loadSRT(_ url: URL) {
    guard let p = project else { return }
    guard let data = try? Data(contentsOf: url),
      let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
    else {
      error = "Cannot read this caption file. Save it as UTF-8 and try again."
      return
    }
    // File times match the edited video, while captions follow the original footage.
    let cues = parseSRT(text).compactMap { c -> Caption? in
      guard c.start < p.duration else { return nil }
      let a = p.original(c.start)
      let k = p.clipIndex(at: c.start).map { (p.clips[$0].rate ?? 1) * p.speed } ?? 1
      let b = min(sourceDuration, a + (c.end - c.start) * k)
      return b > a ? Caption(text: c.text, start: a, end: b) : nil
    }
    guard !cues.isEmpty else {
      error = "No captions that fit this video were found in the file."
      return
    }
    edit { $0.captions = cues }
    notice = "Added \(cues.count) captions."
  }
  func saveSRT() {
    guard let p = project, !p.timelineCaptions.isEmpty else { return }
    let panel = NSSavePanel()
    panel.nameFieldStringValue = (p.name ?? "Captions") + ".srt"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try p.srt.write(to: url, atomically: true, encoding: .utf8)
      saved = url
    } catch { self.error = error.localizedDescription }
  }
  func cancel() {
    gifTask?.cancel()
    session?.cancelExport()
  }
  func export(copy: Bool = false) {
    guard let p = project, progress == nil else { return }
    player.pause()
    let ext = options.gif ? "gif" : "mp4"
    let name = (p.name ?? "Macru").replacingOccurrences(of: "/", with: "-")
      .replacingOccurrences(of: ":", with: ".")
    let url: URL
    if copy {
      let folder = FileManager.default.temporaryDirectory.appending(path: "Macru Clipboard")
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      url = folder.appending(path: name + "." + ext)
    } else {
      let panel = NSSavePanel()
      panel.nameFieldStringValue = name + "." + ext
      panel.allowedContentTypes = [options.gif ? .gif : .mpeg4Movie]
      guard panel.runModal() == .OK, let chosen = panel.url else { return }
      url = chosen
    }
    gifTask = Task {
      await export(p, to: url, options)
      gifTask = nil
      if copy, saved == url {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
        notice = "Copied. Paste it into a chat, email or folder."
      }
    }
  }
  /// Writes to a hidden sibling first, so a failed export never damages an existing file.
  func export(_ p: Project, to url: URL, _ options: ExportOptions) async {
    let target = url.resolvingSymlinksInPath().path
    let inputs = [p.path] + (p.layers ?? []).map(\.path)
    guard !inputs.contains(where: { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path == target })
    else {
      error = "Choose a different name to keep your original recording."
      return
    }
    saved = nil
    progress = 0
    let tmp = url.deletingLastPathComponent().appending(
      path: ".\(UUID()).\(options.gif ? "gif" : "mp4")")
    defer {
      progress = nil
      session = nil
      try? FileManager.default.removeItem(at: tmp)
    }
    do {
      if options.gif {
        let render = try Render(p, limit: Double(min(options.limit, 1280)), fps: 30)
        try await render.gif(to: tmp, range: Span(start: 0, end: p.duration), fps: 15) {
          self.progress = $0
        }
      } else {
        let render = try Render(p, limit: Double(options.limit), fps: options.fps)
        let job = try render.exporter(options.hevc)
        session = job
        let updates = Task {
          while !Task.isCancelled {
            progress = job.progress
            try? await Task.sleep(for: .milliseconds(200))
          }
        }
        defer { updates.cancel() }
        try await job.export(to: tmp, as: .mp4)
      }
      try Task.checkCancellation()
      let fm = FileManager.default
      if fm.fileExists(atPath: url.path) {
        _ = try fm.replaceItemAt(url, withItemAt: tmp)
      } else {
        try fm.moveItem(at: tmp, to: url)
      }
      saved = url
    } catch {
      if session?.status != .cancelled, !Task.isCancelled { self.error = error.localizedDescription }
    }
  }
}
extension Render {
  func exporter(_ hevc: Bool) throws -> AVAssetExportSession {
    guard
      let job = AVAssetExportSession(
        asset: asset,
        presetName: hevc ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
      )
    else { throw Problem("This export format is unavailable.") }
    job.videoComposition = video
    job.audioMix = mix
    job.audioTimePitchAlgorithm = .spectral
    job.shouldOptimizeForNetworkUse = true
    return job
  }
  func gif(
    to url: URL, range: Span, fps: Int = 10, progress: @escaping @MainActor (Float) -> Void
  ) async throws {
    guard range.length > 0, range.length <= 60 else {
      throw Problem("GIF export supports up to 60 seconds. Trim the edit or export MP4.")
    }
    let count = max(1, Int(ceil(range.length * Double(fps) - 0.001)))
    guard
      let dest = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.gif.identifier as CFString, count, nil)
    else { throw Problem("Cannot write GIF.") }
    CGImageDestinationSetProperties(
      dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.videoComposition = video
    generator.requestedTimeToleranceBefore = stamp(0.02)
    generator.requestedTimeToleranceAfter = stamp(0.02)
    // GIF delays are whole hundredths, so spread the rounding to keep the real speed.
    func mark(_ i: Int) -> Double { (min(Double(i) / Double(fps), range.length) * 100).rounded() }
    for i in 0..<count {
      try Task.checkCancellation()
      let delay = max(2, mark(i + 1) - mark(i)) / 100
      let at = min(range.start + Double(i) / Double(fps), max(range.start, range.end - 0.04))
      let frame = try await generator.image(at: stamp(at))
      CGImageDestinationAddImage(
        dest, frame.image,
        [
          kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFDelayTime: delay,
            kCGImagePropertyGIFUnclampedDelayTime: delay,
          ]
        ] as CFDictionary)
      await progress(Float(i + 1) / Float(count))
    }
    guard CGImageDestinationFinalize(dest) else { throw Problem("Could not finish GIF export.") }
  }
}
