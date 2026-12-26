import AVFoundation
import AppKit
import ScreenCaptureKit

struct Focus: Codable, Equatable {
  var t: Double
  var x: Double
  var y: Double
}

struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

/// Fast-changing values live apart from Recorder so only the views that show them update.
final class Meter: ObservableObject {
  @Published fileprivate(set) var seconds = 0
  @Published fileprivate(set) var level: Float = 0
}

/// Stage Manager draws its own frame exactly over each window waiting in the side strip.
/// Such a window is shrunk and tilted, so it cannot be recorded until it is brought forward.
func isInStrip(_ frame: CGRect, _ managed: [CGRect]) -> Bool {
  managed.contains {
    abs($0.minX - frame.minX) < 2 && abs($0.minY - frame.minY) < 2
      && abs($0.width - frame.width) < 2 && abs($0.height - frame.height) < 2
  }
}
let stageManager = "com.apple.WindowManager"

class Recorder: NSObject, ObservableObject, SCRecordingOutputDelegate, SCStreamDelegate {
  @Published var sources = [SCDisplay]()
  @Published var windows = [SCWindow]()
  @Published var source = ""
  @Published var phase = "Ready"
  let meter = Meter()
  var elapsed = 0.0 {
    didSet { if Int(elapsed) != meter.seconds { meter.seconds = Int(elapsed) } }
  }
  @Published var mic = false
  @Published var audio = true
  @Published var pointer = true
  @Published var clicks = true
  @Published var webcam = false
  @Published var smooth = false
  private var camera: FaceCamera?
  private var narration: Mic?
  @Published var micDevice = ""
  @Published var cameraDevice = ""
  @Published var showKeys = false
  var level: Float = 0 {
    didSet { if level != meter.level { meter.level = level } }
  }
  @Published private(set) var marks = [Mark]()
  @Published var drawing = false
  private(set) var keys = [KeyPress]()
  private var discarding = false
  /// The recorded area in global top-left coordinates.
  var bounds: CGRect { frame }
  var cameraPreview: AVCaptureVideoPreviewLayer? { camera?.preview }
  private var cameraOffset = 0.0
  private var micLost = false
  private var lastLevel = 0.0
  private var unavailableSince: Double?
  private var lastFrameUpdate = 0.0
  private var trackedWindow: CGWindowID?
  private var began = 0.0
  private var offset = 0.0
  private(set) var segmentStarts = [Double]()
  private var files = [URL]()
  private(set) var path = [Focus]()
  private(set) var recordedLayers = [Layer]()
  @Published var fps = 30
  @Published var cap = 1920
  @Published var delay = 3
  @Published var area: CGRect?
  @Published var error: String?
  #if MACRI_QA
    var includeTestAudio = false
    var testSpace: Int?
    var refuseMic = false
    var testBounds: CGRect { frame }
    var areaTestWindow: SCWindow?
  #endif
  var directory = URL.moviesDirectory.appending(path: "Macri")
  var done: ((URL, [Focus]) -> Void)?
  private var stream: SCStream?
  private var output: SCRecordingOutput?
  private var url: URL?
  private var timer: Timer?
  private var events = [Focus]()
  private var frame = CGRect.zero
  private var lastSpaceCheck = 0.0
  private var pressed = false
  var busy: Bool { phase != "Ready" }
  var display: SCDisplay? { sources.first { "d\($0.displayID)" == source } }
  var window: SCWindow? { windows.first { "w\($0.windowID)" == source } }

  /// Current position on the recording clock, or nil while nothing is captured.
  var now: Double? { phase == "Recording" ? offset + CACurrentMediaTime() - began : nil }
  func add(_ mark: Mark) { marks.append(mark) }
  func update(_ mark: Mark) {
    if let i = marks.firstIndex(where: { $0.id == mark.id }) { marks[i] = mark }
  }
  func remove(_ id: UUID) { marks.removeAll { $0.id == id } }
  func undoMark() {
    guard let now, let i = marks.lastIndex(where: { $0.end > now }) else { return }
    marks.remove(at: i)
  }
  /// Ends visible drawings now. They stay in the project until this moment.
  func clearMarks() {
    guard let now else { return }
    for i in marks.indices where marks[i].end > now { marks[i].end = max(marks[i].start + 0.06, now) }
  }
  func erase(_ id: UUID) {
    guard let now, let i = marks.firstIndex(where: { $0.id == id }) else { return }
    marks[i].end = max(marks[i].start + 0.06, now)
  }
  func press(_ text: String) {
    guard let now, showKeys else { return }
    if let last = keys.last, last.text == text, now - last.t < 0.05 { return }
    keys.append(KeyPress(t: now, text: text))
  }
  private func availableSpace(_ url: URL) throws -> Int? {
    #if MACRI_QA
      if let testSpace { return testSpace }
    #endif
    return try url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
  }
  @MainActor func reload() async {
    error = nil
    do {
      let content = try await SCShareableContent.excludingDesktopWindows(
        true, onScreenWindowsOnly: true)
      sources = content.displays
      let managed = content.windows.filter {
        $0.owningApplication?.bundleIdentifier == stageManager
      }.map(\.frame)
      windows = content.windows.filter {
        guard $0.windowLayer == 0, !($0.title ?? "").isEmpty, let owner = $0.owningApplication,
          owner.processID != getpid(), owner.bundleIdentifier != stageManager
        else { return false }
        // System helpers such as permission alerts are not something people record.
        if owner.bundleIdentifier.hasPrefix("com.apple."),
          NSRunningApplication(processIdentifier: owner.processID)?.activationPolicy != .regular
        {
          return false
        }
        return $0.frame.width > 100 && $0.frame.height > 80 || isInStrip($0.frame, managed)
      }
      if display == nil && window == nil {
        source = sources.first.map { "d\($0.displayID)" } ?? ""
        area = nil
      }
    } catch {
      sources = []
      windows = []
      source = ""
      area = nil
      self.error =
        "Allow Screen & System Audio Recording in System Settings → Privacy & Security, then reopen Macri. \(error.localizedDescription)"
    }
  }
  /// Bounds of a window and of everything Stage Manager draws, in global top-left coordinates.
  private func placement(_ id: CGWindowID) -> (CGRect?, [CGRect]) {
    let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
    var found: CGRect?
    var managed = [CGRect]()
    for item in list ?? [] {
      guard let b = item[kCGWindowBounds as String] as? NSDictionary,
        let rect = CGRect(dictionaryRepresentation: b)
      else { continue }
      if item[kCGWindowNumber as String] as? CGWindowID == id { found = rect }
      if let pid = item[kCGWindowOwnerPID as String] as? pid_t, pid == managerID {
        managed.append(rect)
      }
    }
    return (found, managed)
  }
  private var managerID: pid_t?
  private func open(_ app: NSRunningApplication) {
    guard let url = app.bundleURL else {
      app.activate()
      return
    }
    let options = NSWorkspace.OpenConfiguration()
    options.activates = true
    options.addsToRecentItems = false
    NSWorkspace.shared.openApplication(at: url, configuration: options)
  }
  /// Raises every window, including one Stage Manager dropped from its side strip.
  /// macOS only allows this from the active app, so Macri steps forward first.
  @MainActor private func raiseAll(_ app: NSRunningApplication) async throws {
    let me = NSApplication.shared
    if !me.isActive { open(.current) }
    for _ in 0..<10 where !me.isActive { try await Task.sleep(for: .milliseconds(100)) }
    me.yieldActivation(to: app)
    app.activate(from: .current, options: [.activateAllWindows])
  }
  /// Brings the chosen window to the front and returns it with its settled size.
  @MainActor private func bringForward(_ w: SCWindow) async throws -> SCWindow {
    guard let pid = w.owningApplication?.processID, pid != getpid(),
      let app = NSRunningApplication(processIdentifier: pid)
    else { return w }
    managerID = NSRunningApplication.runningApplications(withBundleIdentifier: stageManager).first?
      .processIdentifier
    // Works even when recording starts from a shortcut while another app is in front.
    open(app)
    var last: CGRect?
    var steady = 0
    for i in 0..<45 {
      try await Task.sleep(for: .milliseconds(100))
      if i == 12, last == nil || steady == 0 && isInStrip(last!, placement(w.windowID).1) {
        try await raiseAll(app)
      }
      let (now, managed) = placement(w.windowID)
      if let now, now == last, !isInStrip(now, managed) { steady += 1 } else { steady = 0 }
      last = now
      if steady >= 3 { break }
    }
    guard steady >= 3 else {
      throw Problem("Click the window you want to record to bring it to the front, then try again.")
    }
    let content = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: true)
    guard let fresh = content.windows.first(where: { $0.windowID == w.windowID }) else {
      throw Problem("The selected window was closed. Choose another one.")
    }
    return fresh
  }
  @MainActor func record() async {
    let resume = phase == "Paused"
    guard !busy || resume else { return }
    if !resume {
      files = []
      segmentStarts = []
      offset = 0
      events = []
      path = []
      recordedLayers = []
      marks = []
      keys = []
      discarding = false
      elapsed = 0
    }
    error = nil
    phase = "Preparing"
    do {
      if mic {
        #if MACRI_QA
          if refuseMic { throw Problem("Allow microphone access or turn off the microphone.") }
        #endif
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
          throw Problem("Allow microphone access or turn off the microphone.")
        }
      }
      trackedWindow = nil
      let filter: SCContentFilter
      let config = SCStreamConfiguration()
      if let d = display {
        #if MACRI_QA
          guard let isolated = areaTestWindow else {
            throw Problem("Test captures require a fixture.")
          }
          filter = SCContentFilter(display: d, including: [isolated])
        #else
          // Include hidden windows so Macri is always found and its controls stay out of the video.
          let content = try await SCShareableContent.excludingDesktopWindows(
            true, onScreenWindowsOnly: false)
          filter = SCContentFilter(
            display: d,
            excludingApplications: content.applications.filter { $0.processID == getpid() },
            exceptingWindows: [])
        #endif
        frame = d.frame
        if let a = area {
          guard d.frame.intersection(a).equalTo(a) else { throw Problem("Select the area again.") }
          frame = a
          config.sourceRect = a.offsetBy(dx: -d.frame.minX, dy: -d.frame.minY)
        }
      } else if let chosen = window {
        let w = try await bringForward(chosen)
        filter = SCContentFilter(desktopIndependentWindow: w)
        config.ignoreShadowsSingleWindow = true
        frame = w.frame
        trackedWindow = w.windowID
      } else {
        throw Problem("Choose a screen or window first.")
      }
      let scale = min(Double(filter.pointPixelScale), Double(cap) / max(frame.width, frame.height))
      config.width = Int(frame.width * scale / 2) * 2
      config.height = Int(frame.height * scale / 2) * 2
      config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(fps))
      config.showsCursor = pointer && !smooth
      config.capturesAudio = audio
      config.excludesCurrentProcessAudio = true
      #if MACRI_QA
        config.excludesCurrentProcessAudio = !includeTestAudio
      #endif
      // Narration always gets its own file so it stays editable.
      config.captureMicrophone = false
      let dir = directory
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      let file = dir.appending(path: "Take-\(UUID().uuidString.prefix(12)).mp4")
      url = file
      if let space = try availableSpace(dir), space < 150_000_000 {
        throw Problem("Free some disk space before recording.")
      }
      let options = SCRecordingOutputConfiguration()
      options.outputURL = file
      options.outputFileType = .mp4
      options.videoCodecType = .h264
      let out = SCRecordingOutput(configuration: options, delegate: self)
      let capture = SCStream(filter: filter, configuration: config, delegate: self)
      try capture.addRecordingOutput(out)
      stream = capture
      output = out
      if webcam {
        // Open the camera before the countdown so people can frame themselves.
        let cam = FaceCamera()
        cam.deviceID = cameraDevice
        camera = cam
        try await cam.prepare()
        guard stream === capture else { return }
      }
      for n in (0..<(resume ? 0 : delay)).reversed() {
        phase = "Starting in \(n+1)"
        try await Task.sleep(for: .seconds(1))
        guard stream === capture else { return }
      }
      phase = "Starting"
      if let cam = camera {
        phase = "Starting camera"
        try await cam.prime(file.deletingPathExtension().appendingPathExtension("camera.mov"))
        cam.interrupted = { [weak self, weak cam] in
          guard let self, let cam, self.camera === cam else { return }
          self.error = "Webcam disconnected or stopped early. Screen recording continues."
        }
        phase = "Starting"
      }
      if mic {
        let recorder = Mic(file.deletingPathExtension().appendingPathExtension("mic.m4a"))
        narration = recorder
        try await recorder.start(device: micDevice)
      }
      guard stream === capture else { return }
      try await capture.startCapture()
      Task { @MainActor [weak self, weak capture] in
        try? await Task.sleep(for: .seconds(12))
        guard let self, let capture, self.stream === capture, self.phase == "Starting" else {
          return
        }
        self.reset()
        try? await capture.stopCapture()
        self.error =
          "Screen recording did not start. Check capture permissions and the selected window."
      }
    } catch {
      reset()
      if resume { phase = "Paused" }
      self.error = error.localizedDescription
    }
  }
  func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
    DispatchQueue.main.async {
      guard self.output === recordingOutput else { return }
      let elapsed = recordingOutput.recordedDuration.seconds
      self.began = CACurrentMediaTime() - (elapsed.isFinite ? max(0, elapsed) : 0)
      self.cameraOffset = self.camera?.offset(at: self.began) ?? 0
      self.lastSpaceCheck = 0
      self.lastFrameUpdate = -1
      self.unavailableSince = nil
      self.pressed = false
      self.micLost = false

      self.phase = "Recording"
      self.timer = Timer.scheduledTimer(
        withTimeInterval: self.clicks || (self.pointer && self.smooth) ? 1 / 60 : 0.2, repeats: true
      ) {
        [weak self] _ in self?.tick()
      }
      if let timer = self.timer { RunLoop.main.add(timer, forMode: .common) }
    }
  }
  private func tick() {
    let time = offset + CACurrentMediaTime() - began
    if time - elapsed >= 0.1 { elapsed = time }
    if let narration, time - lastLevel > 0.1 || time < lastLevel {
      lastLevel = time
      level = narration.level
    }
    if let narration, narration.idle > 2, !micLost, phase == "Recording" {
      micLost = true
      error = "Microphone stopped early. Screen capture continues."
    }
    if time - lastSpaceCheck > 10 {
      lastSpaceCheck = time
      if let space = try? availableSpace(directory), space < 150_000_000 {
        Task { @MainActor in
          await self.stop()
          self.error = "Recording stopped because disk space is low."
        }
      }
    }
    // Pen strokes are not clicks on the recorded app.
    let down = clicks && !drawing && CGEventSource.buttonState(.combinedSessionState, button: .left)
    defer { pressed = down }
    if let id = trackedWindow,
      down && !pressed || time - lastFrameUpdate >= (pointer && smooth ? 0.15 : 0.5)
    {
      lastFrameUpdate = time
      if let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]],
        let item = info.first,
        item[kCGWindowIsOnscreen as String] as? Bool == true,
        let bounds = item[kCGWindowBounds as String] as? NSDictionary,
        let rect = CGRect(dictionaryRepresentation: bounds), rect.width > 0, rect.height > 0
      {
        frame = rect
        unavailableSince = nil
      } else {
        if unavailableSince == nil { unavailableSince = time }
        if let since = unavailableSince, time - since >= 1.2 {
          timer?.invalidate()
          Task { @MainActor in
            guard self.phase == "Recording" else { return }
            await self.stop()
            self.error = "The selected window is no longer visible. Recording stopped."
          }
        }
      }
    }
    guard unavailableSince == nil, down && !pressed || (pointer && smooth) else { return }
    guard let p = CGEvent(source: nil)?.location, frame.contains(p) else {
      if path.last.map({ $0.x >= 0 }) == true { path.append(Focus(t: time, x: -1, y: -1)) }
      return
    }
    let point = Focus(
      t: time, x: (p.x - frame.minX) / frame.width, y: (p.y - frame.minY) / frame.height)
    if pointer && smooth {
      if point.x != path.last?.x || point.y != path.last?.y || time - (path.last?.t ?? 0) > 0.15 {
        path.append(point)
      }
    }
    if down && !pressed { events.append(point) }
  }
  @MainActor func prepareForSleep() async {
    if phase == "Recording" {
      await stop(pause: true)
    } else if phase.hasPrefix("Starting in") {
      await stop()
    }
  }
  /// Stops and moves this take to the Trash.
  @MainActor func discard() async {
    guard ["Recording", "Paused"].contains(phase) || phase.hasPrefix("Starting in") else { return }
    discarding = true
    await stop()
  }
  @MainActor func stop(pause: Bool = false) async {
    if phase == "Paused" {
      guard !pause else { return }
      await complete()
      return
    }
    if phase.hasPrefix("Starting in") {
      reset()
      return
    }
    guard phase == "Recording", let capture = stream else { return }
    phase = pause ? "Pausing" : "Saving"
    drawing = false
    if let narration { Task { await narration.finish() } }
    Task { @MainActor [weak self, weak capture] in
      try? await Task.sleep(for: .seconds(20))
      guard let self, let capture, self.stream === capture,
        ["Pausing", "Saving"].contains(self.phase)
      else { return }
      self.reset()
      self.error = "Recording could not finish. Check the original segments in Movies/Macri."
    }
    timer?.invalidate()
    do { try await capture.stopCapture() } catch {
      if stream === capture {
        reset()
        self.error = error.localizedDescription
      }
    }
  }
  private func reset() {
    if let mic = narration { Task { await mic.finish() } }
    narration = nil
    level = 0
    drawing = false
    timer?.invalidate()
    timer = nil
    if let cam = camera {
      camera = nil
      Task { @MainActor in _ = await cam.finish() }
    }
    output = nil
    stream = nil
    phase = "Ready"
  }
  func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
    DispatchQueue.main.async {
      guard self.output === recordingOutput, let url = self.url else { return }
      let pause = self.phase == "Pausing"
      self.phase = "Finalizing"
      self.timer?.invalidate()
      self.output = nil
      self.stream = nil
      Task { @MainActor in
        let duration = try? await AVURLAsset(url: url).load(.duration)
        guard let d = duration?.seconds, d.isFinite, d > 0 else {
          self.reset()
          self.error = "Recording has no playable duration."
          return
        }
        if let voice = self.narration {
          self.narration = nil
          let kept = await voice.finish()
          let recorded = kept ? try? await AVURLAsset(url: voice.url).load(.duration) : nil
          if let length = recorded?.seconds, length.isFinite, length > 0,
            let first = voice.started
          {
            // Both clocks count host time, so the lead-in is exact.
            let trim = min(length, max(0, self.began - first))
            let delay = max(0, first - self.began)
            self.recordedLayers.append(
              Layer(
                path: voice.url.path, video: false, start: self.offset + delay, trim: trim,
                length: max(0, min(length - trim, d - delay))))
          } else {
            self.error = "The microphone file is empty. Screen and system audio are preserved."
          }
        }
        let cam = self.camera
        self.camera = nil
        if let cam {
          if let file = await cam.finish() {
            let recorded = try? await AVURLAsset(url: file).load(.duration)
            if let length = recorded?.seconds, length.isFinite, length > 0 {
              let preRoll = min(max(0, -self.cameraOffset), max(0, length - d))
              let delay = max(0, self.cameraOffset)
              self.recordedLayers.append(
                Layer(
                  path: file.path, video: true, start: self.offset + delay, trim: preRoll,
                  length: min(length - preRoll, max(0, d - delay))))
            } else {
              self.error = "The webcam file is empty. Screen footage is preserved."
            }
          } else {
            self.error = "Webcam recording failed. Screen footage is preserved."
          }
        }
        do {
          try await checkpoint(
            url, offset: self.offset, duration: d, events: self.events, path: self.path,
            layers: self.recordedLayers, starts: [0], marks: self.marks, keys: self.keys)
        } catch {
          self.error =
            "Video saved. Could not save the segment project. " + error.localizedDescription
        }
        self.segmentStarts.append(self.offset)
        self.files.append(url)
        self.offset += d
        self.elapsed = self.offset
        if pause { self.phase = "Paused" } else { await self.complete() }
      }
    }
  }
  @MainActor private func complete() async {
    if discarding {
      let all = files.flatMap { [$0, $0.deletingPathExtension().appendingPathExtension("macri")] }
        + recordedLayers.map { URL(fileURLWithPath: $0.path) }
      files = []
      recordedLayers = []
      reset()
      // The Trash keeps an accidental discard recoverable.
      for file in all where FileManager.default.fileExists(atPath: file.path) {
        #if MACRI_QA
          try? FileManager.default.removeItem(at: file)
        #else
          try? FileManager.default.trashItem(at: file, resultingItemURL: nil)
        #endif
      }
      return
    }
    phase = "Joining"
    do {
      let file = try await joinTakes(files)
      if files.count > 1 {
        do {
          try await checkpoint(
            file, offset: 0, duration: offset, events: events, path: path, layers: recordedLayers,
            starts: segmentStarts, marks: marks, keys: keys)
          // The joined project replaces the per-segment recovery projects. Movies stay on disk.
          for part in files {
            try? FileManager.default.removeItem(
              at: part.deletingPathExtension().appendingPathExtension("macri"))
          }
        } catch {
          self.error =
            "Joined movie saved. Save the project manually. " + error.localizedDescription
        }
      }
      reset()
      done?(file, events)
    } catch {
      reset()
      self.error = error.localizedDescription
    }
  }
  func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
    DispatchQueue.main.async {
      guard self.output === recordingOutput else { return }
      self.reset()
      if !self.files.isEmpty { self.phase = "Paused" }
      self.error = error.localizedDescription
    }
  }
  func stream(_ stream: SCStream, didStopWithError error: Error) {
    DispatchQueue.main.async {
      guard self.stream === stream else { return }
      self.reset()
      if !self.files.isEmpty { self.phase = "Paused" }
      self.error = error.localizedDescription
    }
  }
}
