import AVFoundation
import ScreenCaptureKit
import SwiftUI

// MARK: Library

struct Item: Identifiable, Equatable {
  let url: URL
  let name: String
  let movie: String
  let seconds: Double
  let edited: Date
  var id: URL { url }
}
@MainActor final class Library: ObservableObject {
  static let recordings = URL.moviesDirectory.appending(path: "Macru")
  @Published private(set) var items = [Item]()
  @Published private(set) var loaded = false
  let folders: [URL]
  private let cache = NSCache<NSURL, NSImage>()
  init(folders: [URL]? = nil) {
    self.folders =
      folders ?? [
        Library.recordings, Editor.support, Editor.support.appending(path: "Projects"),
      ]
  }
  private struct Summary: Decodable {
    var path: String
    var name: String?
    var clips: [Span]
    var speed: Double?
  }
  nonisolated static func scan(_ folders: [URL]) -> [Item] {
    let fm = FileManager.default
    return folders.flatMap { folder in
      ((try? fm.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
        options: .skipsHiddenFiles)) ?? []).compactMap { url -> Item? in
          guard url.pathExtension == "macru", let data = try? Data(contentsOf: url),
            let s = try? JSONDecoder().decode(Summary.self, from: data)
          else { return nil }
          var movie = s.path
          if !fm.fileExists(atPath: movie) {
            movie = folder.appending(path: URL(fileURLWithPath: movie).lastPathComponent).path
          }
          guard fm.fileExists(atPath: movie) else { return nil }
          let date =
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? .distantPast
          return Item(
            url: url, name: s.name ?? URL(fileURLWithPath: movie).deletingPathExtension()
              .lastPathComponent, movie: movie,
            seconds: s.clips.reduce(0) { $0 + $1.played } / (s.speed ?? 1), edited: date)
        }
    }.sorted { $0.edited > $1.edited }
  }
  func reload() async {
    let folders = folders
    let found = await Task.detached { Library.scan(folders) }.value
    if found != items { items = found }
    if !loaded { loaded = true }
  }
  private var watches = [DispatchSourceFileSystemObject]()
  private var pending: Task<Void, Never>?
  /// Keeps the list in step with the disk while it is on screen, also when files change in Finder.
  func watch() {
    unwatch()
    for folder in folders {
      let fd = Darwin.open(folder.path, O_EVTONLY)
      guard fd >= 0 else { continue }
      let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
      source.setEventHandler { [weak self] in
        MainActor.assumeIsolated { self?.changed() }
      }
      source.setCancelHandler { Darwin.close(fd) }
      source.resume()
      watches.append(source)
    }
  }
  func unwatch() {
    pending?.cancel()
    for w in watches { w.cancel() }
    watches = []
  }
  private func changed() {
    pending?.cancel()
    pending = Task {
      // Deleting a recording touches several files, so wait for the last one.
      try? await Task.sleep(for: .milliseconds(200))
      if Task.isCancelled { return }
      await reload()
    }
  }
  /// False when the project or its movie was deleted or moved. Also drops it from the list.
  func verify(_ item: Item) -> Bool {
    let fm = FileManager.default
    if fm.fileExists(atPath: item.url.path) && fm.fileExists(atPath: item.movie) { return true }
    items.removeAll { $0.id == item.id }
    return false
  }
  func image(_ item: Item) async -> NSImage? {
    let key = URL(fileURLWithPath: item.movie) as NSURL
    if let hit = cache.object(forKey: key) { return hit }
    let gen = AVAssetImageGenerator(asset: AVURLAsset(url: key as URL))
    gen.appliesPreferredTrackTransform = true
    gen.maximumSize = CGSize(width: 480, height: 480)
    guard let frame = try? await gen.image(at: stamp(min(1, item.seconds / 2))) else { return nil }
    let image = NSImage(cgImage: frame.image, size: .zero)
    cache.setObject(image, forKey: key)
    return image
  }
  /// Moves the project to the Trash. Recordings made by Macru go with it, imported files never do.
  func trash(_ item: Item) throws {
    let fm = FileManager.default
    var files = [item.url]
    if let p = try? Editor.read(item.url) {
      let own = Set(folders.map { $0.standardizedFileURL.path } )
      let shared = Set(
        items.filter { $0.id != item.id }.map { URL(fileURLWithPath: $0.movie).standardizedFileURL })
      for path in [p.path] + (p.layers ?? []).map(\.path) {
        let file = URL(fileURLWithPath: path).standardizedFileURL
        let stem = file.lastPathComponent
        guard own.contains(file.deletingLastPathComponent().path),
          stem.hasPrefix("Take-") || stem.hasPrefix("Joined-"), !shared.contains(file),
          fm.fileExists(atPath: file.path)
        else { continue }
        files.append(file)
      }
    }
    for file in files where fm.fileExists(atPath: file.path) {
      try fm.trashItem(at: file, resultingItemURL: nil)
    }
    items.removeAll { $0.id == item.id }
  }
  func rename(_ item: Item, _ name: String) throws {
    var p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: item.url))
    p.name = name
    try Editor.write(p, to: item.url)
  }
}
struct Tile: View {
  let item: Item
  @ObservedObject var library: Library
  let open: () -> Void
  let rename: () -> Void
  let remove: () -> Void
  @State private var image: NSImage?
  @State private var hover = false
  var body: some View {
    Button(action: open) {
      VStack(alignment: .leading, spacing: 8) {
        Color.white.opacity(0.05).aspectRatio(16 / 10, contentMode: .fit)
          .overlay {
            if let image { Image(nsImage: image).resizable().scaledToFill() }
          }.clipShape(RoundedRectangle(cornerRadius: 10))
          .overlay(alignment: .bottomTrailing) {
            Text(shortTime(item.seconds)).font(.system(size: 11, weight: .semibold)).monospacedDigit()
              .padding(.horizontal, 6).padding(.vertical, 3)
              .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 5)).padding(7)
          }
          .overlay {
            if hover {
              Image(systemName: "pencil").font(.system(size: 17, weight: .semibold))
                .frame(width: 46, height: 46).glass(23)
            }
          }
          .overlay(
            RoundedRectangle(cornerRadius: 10).stroke(hover ? accent : Theme.line, lineWidth: 1.5))
        VStack(alignment: .leading, spacing: 2) {
          Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
          Text(item.edited, format: .relative(presentation: .named)).font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
      }.contentShape(Rectangle())
    }.buttonStyle(.plain)
      .overlay(alignment: .bottomTrailing) {
        Menu {
          actions
        } label: {
          Image(systemName: "ellipsis").foregroundStyle(.white)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 26, height: 26)
          .accessibilityLabel("Actions for \(item.name)")
      }
      .onHover { on in withAnimation(.easeOut(duration: 0.15)) { hover = on } }
      .task(id: item.movie) { image = await library.image(item) }
      .contextMenu { actions }
  }
  @ViewBuilder private var actions: some View {
    Button("Edit", action: open)
    Button("Rename…", action: rename)
    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
    Divider()
    Button("Move to Trash", role: .destructive, action: remove)
  }
}
func shortTime(_ v: Double) -> String {
  let n = Int(max(0, v.isFinite ? v.rounded() : 0))
  return n >= 3600
    ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
    : String(format: "%d:%02d", n / 60, n % 60)
}

// MARK: Recording setup

enum Target: String, CaseIterable {
  case screen, window, area
  var symbol: String {
    switch self {
    case .screen: "display"
    case .window: "macwindow"
    case .area: "rectangle.dashed"
    }
  }
  var label: String {
    switch self {
    case .screen: "Screen"
    case .window: "Window"
    case .area: "Area"
    }
  }
}
/// The library of finished recordings. Recording itself starts from the floating widget.
struct Home: View {
  @ObservedObject var library: Library
  let record: () -> Void
  let open: (URL) -> Void
  let choose: () -> Void
  @State private var renaming: Item?
  @State private var name = ""
  @State private var removing: Item?
  @State private var failure: String?
  @State private var search = ""
  private var shown: [Item] {
    search.isEmpty
      ? library.items : library.items.filter { $0.name.localizedCaseInsensitiveContains(search) }
  }
  private func present(_ item: Item) -> Bool {
    if library.verify(item) { return true }
    failure = "“\(item.name)” was deleted or moved, so it was removed from this list."
    return false
  }
  private var recordButton: some View {
    Button(action: record) {
      HStack(spacing: 8) {
        Circle().fill(.white).frame(width: 10, height: 10)
        Text("New recording").fontWeight(.semibold)
      }.padding(.horizontal, 6).padding(.vertical, 3)
    }.buttonStyle(PillStyle(fill: .red))
  }
  private var empty: some View {
    VStack(spacing: 14) {
      Image(systemName: "sparkles.rectangle.stack").font(.system(size: 46, weight: .light))
        .foregroundStyle(accent)
      Text("Make your first video").font(.system(size: 22, weight: .bold))
      Text("Record your screen, then Macru opens it here ready to edit.\nYou can also drop a video on this window.")
        .multilineTextAlignment(.center).foregroundStyle(.secondary).font(.system(size: 14))
      HStack(spacing: 10) {
        recordButton
        Button("Open a video…", action: choose).buttonStyle(PillStyle())
      }.padding(.top, 6)
    }.padding(44).frame(maxWidth: .infinity).pane(24).padding(.top, 60)
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 24) {
        HStack(spacing: 10) {
          Text("Your videos").font(.system(size: 26, weight: .bold))
          Spacer()
          if library.items.count > 5 {
            HStack(spacing: 6) {
              Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
              TextField("Search", text: $search).textFieldStyle(.plain)
            }.font(.system(size: 13)).padding(.horizontal, 11).padding(.vertical, 7)
              .frame(width: 180).pane(9)
          }
          if !library.items.isEmpty {
            Button("Open a video…", action: choose).buttonStyle(PillStyle())
            recordButton
          }
        }
        if library.items.isEmpty && library.loaded { empty }
        if shown.isEmpty && !library.items.isEmpty {
          Text("No video is called “\(search)”.").foregroundStyle(.secondary)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 20)], spacing: 24) {
          ForEach(shown) { item in
            Tile(
              item: item, library: library, open: { if present(item) { open(item.url) } },
              rename: {
                guard present(item) else { return }
                name = item.name
                renaming = item
              }, remove: { removing = item })
          }
        }
      }.frame(maxWidth: 1040).padding(.horizontal, 36).padding(.top, 44).padding(.bottom, 40)
        .frame(maxWidth: .infinity)
    }
    .task {
      library.watch()
      await library.reload()
    }
    .onDisappear { library.unwatch() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) {
      _ in
      // Covers folders that were created or replaced since the list appeared.
      library.watch()
      Task { await library.reload() }
    }
    .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }))
    {
      TextField("Name", text: $name)
      Button("Rename") {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let item = renaming, !clean.isEmpty {
          do { try library.rename(item, clean) } catch { failure = error.localizedDescription }
          Task { await library.reload() }
        }
      }
      Button("Cancel", role: .cancel) {}
    }
    .confirmationDialog(
      "Move “\(removing?.name ?? "")” to the Trash?",
      isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
      titleVisibility: .visible
    ) {
      Button("Move to Trash", role: .destructive) {
        if let item = removing {
          do { try library.trash(item) } catch { failure = error.localizedDescription }
        }
      }
    }
    .alert(
      "Macru", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    ) {
      Button("OK") {}
    } message: {
      Text(failure ?? "")
    }
  }
}
struct RecordingOptions: View {
  @ObservedObject var rec: Recorder
  var body: some View {
    Form {
      Picker("Quality", selection: $rec.cap) {
        Text("720p").tag(1280)
        Text("1080p").tag(1920)
        Text("1440p").tag(2560)
        Text("4K").tag(3840)
      }
      Picker("Frame rate", selection: $rec.fps) {
        Text("30 fps").tag(30)
        Text("60 fps").tag(60)
      }
      Picker("Countdown", selection: $rec.delay) {
        Text("Off").tag(0)
        Text("3 seconds").tag(3)
        Text("5 seconds").tag(5)
        Text("10 seconds").tag(10)
      }
      Toggle("Show cursor", isOn: $rec.pointer)
      Toggle("Smooth cursor", isOn: $rec.smooth).disabled(!rec.pointer)
      Toggle("Zoom in on clicks", isOn: $rec.clicks)
      Toggle(
        "Show keyboard shortcuts",
        isOn: Binding(
          get: { rec.showKeys },
          set: { on in
            if on && !KeyWatcher.allowed { Access.keys.request() }
            rec.showKeys = on
          }))
      if rec.showKeys {
        Text(
          "Only shortcuts with ⌘ or ⌃ are saved, never ordinary typing. Needs Input Monitoring permission."
        ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }.formStyle(.grouped).frame(width: 330, height: rec.showKeys ? 366 : 316)
      .scrollDisabled(true).preferredColorScheme(.dark)
  }
}
extension Recorder {
  func persist(_ d: UserDefaults = .standard) {
    d.set(
      [
        "mic": mic, "audio": audio, "pointer": pointer, "clicks": clicks, "webcam": webcam,
        "smooth": smooth, "keys": showKeys, "fps": fps, "cap": cap, "delay": delay,
        "micDevice": micDevice, "cameraDevice": cameraDevice,
      ] as [String: Any], forKey: "recorder")
  }
  func restore(_ d: UserDefaults = .standard) {
    let v = d.dictionary(forKey: "recorder") ?? [:]
    // First launch uses the settings most people want.
    mic = v["mic"] as? Bool ?? false
    audio = v["audio"] as? Bool ?? true
    pointer = v["pointer"] as? Bool ?? true
    clicks = v["clicks"] as? Bool ?? true
    webcam = v["webcam"] as? Bool ?? false
    smooth = v["smooth"] as? Bool ?? true
    showKeys = v["keys"] as? Bool ?? false
    fps = [30, 60].contains(v["fps"] as? Int) ? v["fps"] as! Int : 60
    cap = [1280, 1920, 2560, 3840].contains(v["cap"] as? Int) ? v["cap"] as! Int : 2560
    delay = [0, 3, 5, 10].contains(v["delay"] as? Int) ? v["delay"] as! Int : 3
    micDevice = v["micDevice"] as? String ?? ""
    cameraDevice = v["cameraDevice"] as? String ?? ""
  }
}
