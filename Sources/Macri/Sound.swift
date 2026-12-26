import AVFoundation
import AudioToolbox
import CoreAudio

/// Calls body with mono 16 kHz float samples for the whole file.
func eachSample(_ url: URL, _ body: (UnsafeBufferPointer<Float>) -> Void) async throws {
  let asset = AVURLAsset(url: url)
  let tracks = try await asset.loadTracks(withMediaType: .audio)
  guard !tracks.isEmpty else { throw Problem("This recording has no audio.") }
  let reader = try AVAssetReader(asset: asset)
  let out = AVAssetReaderAudioMixOutput(
    audioTracks: tracks,
    audioSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000.0, AVNumberOfChannelsKey: 1,
      AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
      AVLinearPCMIsBigEndianKey: false,
    ])
  guard reader.canAdd(out) else { throw Problem("Cannot read audio.") }
  reader.add(out)
  guard reader.startReading() else { throw reader.error ?? Problem("Cannot read audio.") }
  var data = [Float]()
  while let sample = out.copyNextSampleBuffer() {
    try Task.checkCancellation()
    guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
    let n = CMBlockBufferGetDataLength(block) / 4
    if data.count < n { data = [Float](repeating: 0, count: n) }
    guard
      data.withUnsafeMutableBytes({
        CMBlockBufferCopyDataBytes(
          block, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress!)
      }) == noErr
    else { throw Problem("Cannot decode audio samples.") }
    data.withUnsafeBufferPointer { body(UnsafeBufferPointer(rebasing: $0[0..<n])) }
  }
  if let error = reader.error { throw error }
}
/// Root mean square level for each window.
func loudness(_ url: URL, window: Double) async throws -> [Float] {
  let size = max(1, Int(window * 16000))
  var out = [Float]()
  var sum: Float = 0
  var n = 0
  try await eachSample(url) { samples in
    for v in samples {
      sum += v * v
      n += 1
      if n == size {
        out.append(sqrt(sum / Float(size)))
        sum = 0
        n = 0
      }
    }
  }
  if n > 0 { out.append(sqrt(sum / Float(n))) }
  return out
}
/// Finds quiet stretches. The threshold adapts to the room noise in this recording.
func quietSpans(_ level: [Float], window: Double, minimum: Double = 0.9, pad: Double = 0.18)
  -> [Span]
{
  guard level.count > 4 else { return [] }
  let sorted = level.sorted()
  let floor = sorted[sorted.count / 10]
  let loud = sorted[sorted.count * 95 / 100]
  guard loud > 0.003 else { return [] }
  let threshold = max(0.0015, min(loud * 0.12, max(floor * 2.5, loud * 0.03)))
  var out = [Span]()
  var begin: Int?
  for i in 0...level.count {
    if i < level.count, level[i] < threshold {
      if begin == nil { begin = i }
    } else if let b = begin {
      let head = b == 0 ? 0 : pad
      let tail = i == level.count ? 0 : pad
      let a = Double(b) * window
      let z = Double(i) * window
      if z - a >= minimum { out.append(Span(start: a + head, end: z - tail)) }
      begin = nil
    }
  }
  return out
}
extension Project {
  /// Microphone layers if present, otherwise the source movie.
  var voices: [Layer] {
    let mics = (layers ?? []).filter { !$0.video && $0.path.hasSuffix(".mic.m4a") }
    return mics.isEmpty ? [Layer(path: path, video: false)] : mics
  }
  /// Ranges of original footage where nobody speaks.
  func silences() async throws -> [Span] {
    let window = 0.02
    var result: [Span]?
    let total = clips.map(\.end).max() ?? 0
    for v in voices {
      let level = try await loudness(URL(fileURLWithPath: v.path), window: window)
      let length = v.length ?? Double(level.count) * window - v.trim
      let a = min(level.count, Int(v.trim / window))
      let b = min(level.count, max(a, Int((v.trim + length) / window)))
      var quiet = quietSpans(Array(level[a..<b]), window: window).map {
        Span(start: $0.start + v.start, end: $0.end + v.start)
      }
      // Outside its own range a layer is always silent.
      if v.start > 0 { quiet.append(Span(start: 0, end: v.start)) }
      if v.start + length < total { quiet.append(Span(start: v.start + length, end: total)) }
      result = result.map { intersect($0, quiet) } ?? merge(quiet)
    }
    return (result ?? []).filter { $0.length >= 0.4 }
  }
}
func merge(_ spans: [Span]) -> [Span] {
  var out = [Span]()
  for s in spans.sorted(by: { $0.start < $1.start }) {
    if let last = out.last, s.start <= last.end + 0.001 {
      out[out.count - 1].end = max(last.end, s.end)
    } else {
      out.append(s)
    }
  }
  return out
}
func intersect(_ a: [Span], _ b: [Span]) -> [Span] {
  let b = merge(b)
  return merge(
    a.flatMap { x in
      b.compactMap { y in
        let s = max(x.start, y.start)
        let e = min(x.end, y.end)
        return e > s ? Span(start: s, end: e) : nil
      }
    })
}

/// Removes background noise and evens out speech with built-in audio units. Nothing is uploaded.
func enhanceVoice(_ url: URL, to destination: URL) async throws {
  try await Task.detached(priority: .userInitiated) {
    let pcm = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).caf")
    defer { try? FileManager.default.removeItem(at: pcm) }
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
    // Decode through the asset reader because movie files are not always readable as audio files.
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    guard !tracks.isEmpty else { throw Problem("This recording has no audio.") }
    let reader = try AVAssetReader(asset: asset)
    let out = AVAssetReaderAudioMixOutput(
      audioTracks: tracks,
      audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000.0, AVNumberOfChannelsKey: 1,
        AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
        AVLinearPCMIsBigEndianKey: false,
      ])
    reader.add(out)
    guard reader.startReading() else { throw reader.error ?? Problem("Cannot read audio.") }
    var frames: AVAudioFramePosition = 0
    do {
      let file = try AVAudioFile(
        forWriting: pcm, settings: format.settings, commonFormat: .pcmFormatFloat32,
        interleaved: false)
      while let sample = out.copyNextSampleBuffer() {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
        let n = CMBlockBufferGetDataLength(block) / 4
        guard n > 0,
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))
        else { continue }
        buffer.frameLength = AVAudioFrameCount(n)
        CMBlockBufferCopyDataBytes(
          block, atOffset: 0, dataLength: n * 4, destination: buffer.floatChannelData![0])
        try file.write(from: buffer)
        frames += AVAudioFramePosition(n)
      }
    }
    if let error = reader.error { throw error }
    guard frames > 0 else { throw Problem("This recording has no audio.") }
    let input = try AVAudioFile(forReading: pcm)
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    func effect(_ type: OSType) -> AVAudioUnitEffect {
      AVAudioUnitEffect(
        audioComponentDescription: AudioComponentDescription(
          componentType: kAudioUnitType_Effect, componentSubType: type,
          componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0,
          componentFlagsMask: 0))
    }
    let isolate = effect(kAudioUnitSubType_AUSoundIsolation)
    let level = effect(kAudioUnitSubType_DynamicsProcessor)
    let limit = effect(kAudioUnitSubType_PeakLimiter)
    for node in [player, isolate, level, limit] { engine.attach(node) }
    engine.connect(player, to: isolate, format: format)
    engine.connect(isolate, to: level, format: format)
    engine.connect(level, to: limit, format: format)
    engine.connect(limit, to: engine.mainMixerNode, format: format)
    AudioUnitSetParameter(
      isolate.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent),
      kAudioUnitScope_Global, 0, 90, 0)
    AudioUnitSetParameter(
      level.audioUnit, kDynamicsProcessorParam_Threshold, kAudioUnitScope_Global, 0, -24, 0)
    AudioUnitSetParameter(
      level.audioUnit, kDynamicsProcessorParam_OverallGain, kAudioUnitScope_Global, 0, 6, 0)
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
    try engine.start()
    defer { engine.stop() }
    let latency = [isolate, level, limit].reduce(0.0) { $0 + $1.auAudioUnit.latency }
    var skip = AVAudioFramePosition((latency * 48000).rounded())
    let total = frames + skip
    player.scheduleFile(input, at: nil, completionHandler: nil)
    player.play()
    let partial = destination.deletingLastPathComponent().appending(path: ".\(UUID()).m4a")
    defer { try? FileManager.default.removeItem(at: partial) }
    do {
      let output = try AVAudioFile(
        forWriting: partial,
        settings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000.0, AVNumberOfChannelsKey: 1,
          AVEncoderBitRateKey: 128000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
      while engine.manualRenderingSampleTime < total {
        try Task.checkCancellation()
        let count = AVAudioFrameCount(min(4096, total - engine.manualRenderingSampleTime))
        guard try engine.renderOffline(count, to: buffer) == .success else {
          throw Problem("Voice cleanup stopped early.")
        }
        // Drop processing latency so speech stays in sync with the picture.
        if skip >= AVAudioFramePosition(buffer.frameLength) {
          skip -= AVAudioFramePosition(buffer.frameLength)
          continue
        }
        if skip > 0 {
          let n = Int(buffer.frameLength) - Int(skip)
          let p = buffer.floatChannelData![0]
          memmove(p, p + Int(skip), n * 4)
          buffer.frameLength = AVAudioFrameCount(n)
          skip = 0
        }
        try output.write(from: buffer)
      }
    }
    _ = try? FileManager.default.removeItem(at: destination)
    try FileManager.default.moveItem(at: partial, to: destination)
  }.value
}

/// Seconds between a sound reaching a microphone and macOS time-stamping it.
/// Capture timestamps leave this out, and Bluetooth microphones can add a lot.
func inputLatency(_ uid: String) -> Double {
  func read<T>(
    _ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope, _ empty: T
  ) -> T {
    var address = AudioObjectPropertyAddress(
      mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var value = empty
    var size = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : empty
  }
  var address = AudioObjectPropertyAddress(
    mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
    mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
  var name = uid as CFString
  var device = AudioObjectID(kAudioObjectUnknown)
  var size = UInt32(MemoryLayout<AudioObjectID>.size)
  guard
    AudioObjectGetPropertyData(
      AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), &name,
      &size, &device) == noErr, device != kAudioObjectUnknown
  else { return 0 }
  let input = kAudioObjectPropertyScopeInput
  let global = kAudioObjectPropertyScopeGlobal
  // Every device here has at least one input stream; the first one carries the latency.
  var list = AudioObjectPropertyAddress(
    mSelector: kAudioDevicePropertyStreams, mScope: input,
    mElement: kAudioObjectPropertyElementMain)
  var bytes: UInt32 = 0
  AudioObjectGetPropertyDataSize(device, &list, 0, nil, &bytes)
  var streams = [AudioObjectID](
    repeating: 0, count: Int(bytes) / MemoryLayout<AudioObjectID>.size)
  if !streams.isEmpty { AudioObjectGetPropertyData(device, &list, 0, nil, &bytes, &streams) }
  var frames = Double(read(device, kAudioDevicePropertyLatency, input, UInt32(0)))
  frames += Double(read(device, kAudioDevicePropertySafetyOffset, input, UInt32(0)))
  frames += Double(read(device, kAudioDevicePropertyBufferFrameSize, global, UInt32(0)))
  if let s = streams.first {
    frames += Double(read(s, kAudioStreamPropertyLatency, global, UInt32(0)))
  }
  let rate = read(device, kAudioDevicePropertyNominalSampleRate, global, Float64(0))
  return rate > 0 ? min(0.5, frames / rate) : 0
}

/// Records one microphone to its own AAC file and keeps the host time of the first sample.
final class Mic: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
  let url: URL
  private let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "org.macri.mic")
  private var writer: AVAssetWriter?
  private var input: AVAssetWriterInput?
  private var done = false
  private var latency = 0.0
  private var first: Double?
  private var last = 0.0
  private var peak: Float = 0
  init(_ url: URL) { self.url = url }
  var started: Double? { queue.sync { first } }
  /// Time since audio last arrived, used to notice a disconnected device.
  var idle: Double { queue.sync { first == nil ? 0 : CACurrentMediaTime() - last } }
  var level: Float {
    queue.sync {
      defer { peak *= 0.6 }
      return peak
    }
  }
  static var devices: [AVCaptureDevice] {
    AVCaptureDevice.DiscoverySession(
      deviceTypes: [.microphone], mediaType: .audio, position: .unspecified
    ).devices
  }
  func start(device id: String?) async throws {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      queue.async { [self] in
        do {
          let chosen = id.flatMap { $0.isEmpty ? nil : AVCaptureDevice(uniqueID: $0) }
          guard let device = chosen ?? AVCaptureDevice.default(for: .audio) else {
            throw Problem("No microphone connected.")
          }
          let source = try AVCaptureDeviceInput(device: device)
          guard session.canAddInput(source) else { throw Problem("Microphone unavailable.") }
          session.addInput(source)
          let out = AVCaptureAudioDataOutput()
          out.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000.0,
            AVNumberOfChannelsKey: 1, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
          ]
          guard session.canAddOutput(out) else { throw Problem("Cannot record the microphone.") }
          session.addOutput(out)
          try prepareWriter()
          latency = inputLatency(device.uniqueID)
          out.setSampleBufferDelegate(self, queue: queue)
          session.startRunning()
          guard session.isRunning else { throw Problem("Microphone failed to start.") }
          c.resume()
        } catch { c.resume(throwing: error) }
      }
    }
  }
  func prepareWriter() throws {
    let w = try AVAssetWriter(outputURL: url, fileType: .m4a)
    let i = AVAssetWriterInput(
      mediaType: .audio,
      outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 128000,
      ])
    i.expectsMediaDataInRealTime = true
    guard w.canAdd(i) else { throw Problem("Cannot start the separate microphone track.") }
    w.add(i)
    guard w.startWriting() else {
      throw w.error ?? Problem("Cannot start the separate microphone track.")
    }
    writer = w
    input = i
  }
  func captureOutput(
    _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection
  ) {
    let clock = session.synchronizationClock ?? CMClockGetHostTimeClock()
    let host = CMSyncConvertTime(
      sample.presentationTimeStamp, from: clock, to: CMClockGetHostTimeClock())
    append(sample, host: host.seconds - latency)
  }
  func append(_ sample: CMSampleBuffer, host: Double) {
    guard !done, let writer, let input else { return }
    if first == nil {
      writer.startSession(atSourceTime: sample.presentationTimeStamp)
      first = host
    }
    last = CACurrentMediaTime()
    if let block = CMSampleBufferGetDataBuffer(sample) {
      let n = CMBlockBufferGetDataLength(block) / 4
      var values = [Float](repeating: 0, count: n)
      _ = values.withUnsafeMutableBytes {
        CMBlockBufferCopyDataBytes(
          block, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress!)
      }
      for v in values where abs(v) > peak { peak = abs(v) }
    }
    if input.isReadyForMoreMediaData { input.append(sample) }
  }
  private var waiting = [CheckedContinuation<Bool, Never>]()
  private var outcome: Bool?
  /// Returns false when nothing was recorded. Safe to call more than once.
  @discardableResult func finish() async -> Bool {
    await withCheckedContinuation { c in
      queue.async { [self] in
        if let outcome {
          c.resume(returning: outcome)
          return
        }
        waiting.append(c)
        guard !done else { return }
        done = true
        if session.isRunning { session.stopRunning() }
        guard let writer, first != nil, writer.status == .writing else {
          if writer?.status == .writing { writer?.cancelWriting() }
          settle(false)
          return
        }
        input?.markAsFinished()
        writer.finishWriting {
          self.queue.async { self.settle(writer.status == .completed) }
        }
      }
    }
  }
  private func settle(_ value: Bool) {
    outcome = value
    for c in waiting { c.resume(returning: value) }
    waiting = []
  }
}
