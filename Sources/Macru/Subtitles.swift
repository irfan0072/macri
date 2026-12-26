import AVFoundation
import Speech

@MainActor final class Transcriber {
  nonisolated static let languages = SFSpeechRecognizer.supportedLocales().map {
    $0.identifier.replacingOccurrences(of: "_", with: "-")
  }.sorted()
  /// Languages whose on-device model is installed on this Mac.
  nonisolated static let ready = languages.filter {
    SFSpeechRecognizer(locale: Locale(identifier: $0))?.supportsOnDeviceRecognition == true
  }
  static let silent = "No speech detected."
  private var task: SFSpeechRecognitionTask?
  private var continuation: CheckedContinuation<[Caption], Error>?
  private var requestID = UUID()
  private var timer: Task<Void, Never>?
  private func finish(_ result: Result<[Caption], Error>) {
    requestID = UUID()
    let pending = continuation
    continuation = nil
    timer?.cancel()
    timer = nil
    task?.cancel()
    task = nil
    pending?.resume(with: result)
  }
  func cancel() { finish(.failure(CancellationError())) }
  func run(_ url: URL, locale: String, segmentStarts: [Double] = [], progress: (Double) -> Void)
    async throws -> [Caption]
  {
    let asset = AVURLAsset(url: url)
    guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
      throw Problem("This recording has no audio.")
    }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)),
      recognizer.supportsOnDeviceRecognition
    else {
      throw Problem(
        "On-device speech recognition unavailable. Install a supported Dictation language in System Settings."
      )
    }
    let status = await withCheckedContinuation { c in
      SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
    }
    guard status == .authorized else {
      throw Problem("Allow speech recognition in Privacy & Security.")
    }
    let duration = try await asset.load(.duration).seconds
    guard duration.isFinite, duration > 0, duration < 864000 else {
      throw Problem("Invalid audio duration.")
    }
    var result = [Caption]()
    let boundaries =
      [0.0] + Set(segmentStarts.filter { $0 > 0 && $0 < duration }).sorted() + [duration]
    let chunks = zip(boundaries, boundaries.dropFirst()).flatMap { a, b in
      stride(from: a, to: b, by: 45.0).map { Span(start: $0, end: min(b, $0 + 45)) }
    }
    for chunk in chunks {
      let start = chunk.start
      try Task.checkCancellation()
      let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).wav")
      defer { try? FileManager.default.removeItem(at: file) }
      guard try await speechAudio(url, range: chunk, to: file) else {
        progress(chunk.end / duration)
        continue
      }
      try Task.checkCancellation()
      let request = SFSpeechURLRecognitionRequest(url: file)
      request.requiresOnDeviceRecognition = true
      request.shouldReportPartialResults = false
      request.addsPunctuation = true
      let cues: [Caption] = try await withCheckedThrowingContinuation { c in
        let id = UUID()
        requestID = id
        continuation = c
        timer = Task {
          try? await Task.sleep(for: .seconds(100))
          if !Task.isCancelled && self.requestID == id {
            self.finish(.failure(Problem("Speech recognition timed out.")))
          }
        }
        task = recognizer.recognitionTask(with: request) { [weak self] response, error in
          let words = response?.bestTranscription.segments ?? []
          let final = response?.isFinal == true
          DispatchQueue.main.async {
            guard self?.requestID == id, self?.continuation != nil else { return }
            if let error {
              if (error as NSError).code == 1110 {
                self?.finish(.success([]))
              } else {
                self?.finish(.failure(error))
              }
            } else if final {
              var out = [Caption]()
              for word in words {
                let a = start + word.timestamp
                let b = min(chunk.end, a + max(word.duration, 0.12))
                guard b > a else { continue }
                if let last = out.last, a - last.end < 0.55, b - last.start < 4,
                  last.text.count + word.substring.count < 45
                {
                  out[out.count - 1].text += " " + word.substring
                  out[out.count - 1].end = b
                } else {
                  out.append(Caption(text: word.substring, start: a, end: b))
                }
              }
              self?.finish(.success(out))
            }
          }
        }
      }
      result += cues
      progress(chunk.end / duration)
    }
    guard !result.isEmpty else { throw Problem(Transcriber.silent) }
    return result
  }
}

// Decode each bounded chunk once. Keep the original timing, including leading silence.
private func speechAudio(_ url: URL, range: Span, to destination: URL) async throws -> Bool {
  let asset = AVURLAsset(url: url)
  let tracks = try await asset.loadTracks(withMediaType: .audio)
  let reader = try AVAssetReader(asset: asset)
  let settings: [String: Any] = [
    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000.0,
    AVNumberOfChannelsKey: 1, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
    AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
  ]
  let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
  guard reader.canAdd(output) else {
    throw Problem("Audio cannot be converted for speech recognition.")
  }
  reader.add(output)
  reader.timeRange = CMTimeRange(start: stamp(range.start), end: stamp(range.end))
  guard reader.startReading() else { throw reader.error ?? Problem("Cannot read audio.") }
  let count = Int(ceil(range.length * 16000))
  guard count > 0, let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
    let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
    let samples = pcm.floatChannelData?[0]
  else { throw Problem("Cannot allocate speech buffer.") }
  pcm.frameLength = AVAudioFrameCount(count)
  samples.update(repeating: 0, count: count)
  while let sample = output.copyNextSampleBuffer() {
    try Task.checkCancellation()
    guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
    let time = sample.presentationTimeStamp.seconds - range.start
    guard time.isFinite, abs(time) < 100 else { continue }
    let offset = Int((time * 16000).rounded())
    let from = max(0, -offset)
    let into = max(0, offset)
    let length = min(count - into, CMBlockBufferGetDataLength(block) / 4 - from)
    if length > 0 {
      let status = CMBlockBufferCopyDataBytes(
        block, atOffset: from * 4, dataLength: length * 4, destination: samples.advanced(by: into))
      guard status == noErr else { throw Problem("Cannot decode audio samples.") }
    }
  }
  if let error = reader.error { throw error }
  var peak: Float = 0
  for i in 0..<count { peak = max(peak, abs(samples[i])) }
  guard peak > 0.0001 else { return false }
  let gain = min(12, 0.88 / peak)
  for i in 0..<count { samples[i] *= gain }
  let file = try AVAudioFile(
    forWriting: destination,
    settings: [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000.0, AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
    ])
  try file.write(from: pcm)
  return true
}
