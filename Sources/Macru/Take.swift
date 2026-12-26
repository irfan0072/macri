import AVFoundation
import AppKit

final class FaceCamera: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
  let session = AVCaptureSession()
  /// Joined to the session before it runs. Adding a preview later rebuilds the camera
  /// pipeline and ends a recording that has already started.
  let preview: AVCaptureVideoPreviewLayer
  override init() {
    preview = AVCaptureVideoPreviewLayer(session: session)
    preview.videoGravity = .resizeAspectFill
    super.init()
  }
  var deviceID = ""
  static var devices: [AVCaptureDevice] {
    AVCaptureDevice.DiscoverySession(
      deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video,
      position: .unspecified
    ).devices
  }
  private let output = AVCaptureMovieFileOutput()
  private let queue = DispatchQueue(label: "org.macru.camera")
  private var completion: CheckedContinuation<URL?, Never>?
  private var result: URL?
  private var finished = false
  private var url: URL?
  private(set) var started: Double?
  private var stopping = false
  var interrupted: (() -> Void)?
  @MainActor func prime(_ file: URL) async throws {
    begin(file)
    for _ in 0..<160 {
      if finished { break }
      if started != nil {
        let seconds = output.recordedDuration.seconds
        if seconds.isFinite && seconds > 0 {
          started = CACurrentMediaTime() - seconds
          return
        }
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    throw Problem("No webcam frames arrived. Check the camera and try again.")
  }
  @MainActor func offset(at time: Double) -> Double {
    let duration = output.recordedDuration.seconds
    let first =
      duration.isFinite && duration > 0 ? CACurrentMediaTime() - duration : (started ?? time)
    return first - time
  }
  func prepare() async throws {
    guard await AVCaptureDevice.requestAccess(for: .video) else {
      throw Problem("Allow Camera access or disable webcam recording.")
    }
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      queue.async { [self] in
        do {
          guard
            let camera = (deviceID.isEmpty ? nil : AVCaptureDevice(uniqueID: deviceID))
              ?? AVCaptureDevice.default(for: .video)
          else {
            throw Problem("No camera connected.")
          }
          let input = try AVCaptureDeviceInput(device: camera)
          if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
          guard session.canAddInput(input) else { throw Problem("Camera unavailable.") }
          session.addInput(input)
          guard session.canAddOutput(output) else { throw Problem("Cannot start webcam output.") }
          session.addOutput(output)
          if let c = preview.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true
          }
          session.startRunning()
          guard session.isRunning else { throw Problem("Camera failed to start.") }
          c.resume()
        } catch { c.resume(throwing: error) }
      }
    }
  }
  func begin(_ file: URL) {
    url = file
    queue.async { [self] in output.startRecording(to: file, recordingDelegate: self) }
  }
  func fileOutput(
    _ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
    from connections: [AVCaptureConnection]
  ) {
    let time = CACurrentMediaTime()
    DispatchQueue.main.async { self.started = time }
  }
  func fileOutput(
    _ output: AVCaptureFileOutput, didFinishRecordingTo fileURL: URL,
    from connections: [AVCaptureConnection], error: Error?
  ) {
    DispatchQueue.main.async {
      self.finished = true
      if !self.stopping { self.interrupted?() }
      if error == nil
        || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
      {
        self.result = fileURL
      }
      self.completion?.resume(returning: self.result)
      self.completion = nil
    }
  }
  @MainActor func finish() async -> URL? {
    stopping = true
    defer { queue.async { [self] in session.stopRunning() } }
    guard url != nil, !finished else { return result }
    return await withCheckedContinuation { c in
      completion = c
      queue.async { [self] in output.stopRecording() }
      DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
        self.completion?.resume(returning: nil)
        self.completion = nil
      }
    }
  }
}
func joinTakes(_ files: [URL]) async throws -> URL {
  guard let first = files.first else { throw Problem("No recorded segments.") }
  if files.count == 1 { return first }
  let composition = AVMutableComposition()
  var tracks = [AVMutableCompositionTrack]()
  var offset = CMTime.zero
  for file in files {
    let asset = AVURLAsset(url: file)
    let source =
      try await asset.loadTracks(withMediaType: .video) + asset.loadTracks(withMediaType: .audio)
    guard source.first?.mediaType == .video else { throw Problem("A segment is missing video.") }
    if tracks.isEmpty {
      tracks = source.compactMap {
        composition.addMutableTrack(
          withMediaType: $0.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid)
      }
    }
    guard source.count == tracks.count else {
      throw Problem("Audio tracks changed. Original segments are available in Movies/Macru.")
    }
    for (dst, src) in zip(tracks, source) {
      let range = try await src.load(.timeRange)
      try dst.insertTimeRange(range, of: src, at: offset + range.start)
    }
    offset = offset + (try await asset.load(.duration))
  }
  let url = first.deletingLastPathComponent().appending(path: "Joined-\(UUID()).mp4")
  guard
    let job = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
  else { throw Problem("Cannot join segments.") }
  try await job.export(to: url, as: .mp4)
  return url
}

// Persist each finalized take independently, even when a later join fails.
func checkpoint(
  _ file: URL, offset: Double, duration: Double, events: [Focus], path: [Focus], layers: [Layer],
  starts: [Double], marks: [Mark] = [], keys: [KeyPress] = []
) async throws {
  try await Task.detached(priority: .utility) {
    func relative(_ samples: [Focus]) -> [Focus] {
      samples.compactMap { sample in
        let t = sample.t - offset
        guard t >= 0, t < duration else { return nil }
        return Focus(t: t, x: sample.x, y: sample.y)
      }
    }
    let local = layers.compactMap { layer -> Layer? in
      guard layer.start >= offset, layer.start < offset + duration else { return nil }
      var result = layer
      result.start -= offset
      return result
    }
    var edit = Project(
      path: file.path, clips: [Span(start: 0, end: duration)], points: relative(events),
      segmentStarts: starts, layers: local, cursor: relative(path))
    edit.zooms = autoZooms(edit.points, limit: duration)
    edit.marks = marks.compactMap { mark in
      let a = max(0, mark.start - offset)
      let b = min(duration, mark.end - offset)
      guard b - a > 0.05 else { return nil }
      var result = mark
      result.start = a
      result.end = b
      return result
    }
    edit.keys = keys.compactMap {
      let t = $0.t - offset
      return t >= 0 && t < duration ? KeyPress(t: t, text: $0.text) : nil
    }
    edit.name = "Recording " + Date().formatted(
      .dateTime.day().month(.abbreviated).hour().minute())
    let sidecar = file.deletingPathExtension().appendingPathExtension("macru")
    try JSONEncoder().encode(edit).write(to: sidecar, options: .atomic)
  }.value
}
