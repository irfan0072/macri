import AVFoundation
import AppKit
import ScreenCaptureKit
import Speech

@main @MainActor struct Hardware {
  static let root = Bundle.main.bundleURL.deletingLastPathComponent()
  static let logFile = root.appending(path: "results.txt")
  static var lines = [String]()
  static let label = NSTextField(labelWithString: "Macri device test")
  static var stage = "Preparing"
  static var files: URL { root.appending(path: "private-media") }
  static func note(_ line: String) {
    stage = line
    lines.append(line)
    try? lines.joined(separator: "\n").write(to: logFile, atomically: true, encoding: .utf8)
  }
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    Task { @MainActor in
      let win = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 840, height: 260), styleMask: [.titled],
        backing: .buffered, defer: false)
      win.title = "Macri QA • Local recording test"
      win.center()
      label.frame = NSRect(x: 24, y: 32, width: 792, height: 180)
      label.font = .monospacedSystemFont(ofSize: 17, weight: .medium)
      label.maximumNumberOfLines = 6
      win.contentView?.addSubview(label)
      win.makeKeyAndOrderFront(nil)
      app.activate(ignoringOtherApps: true)
      let start = CACurrentMediaTime()
      let timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { _ in
        MainActor.assumeIsolated {
          label.stringValue =
            "Macri hardware verification   " + clockText(CACurrentMediaTime() - start) + "\n"
            + stage + "\nTest recordings stay local and are removed on completion."
        }
      }
      do {
        try FileManager.default.createDirectory(
          at: files, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try await Task.sleep(for: .milliseconds(500))
        let list = try await SCShareableContent.currentProcess
        guard let window = list.windows.first(where: { $0.windowID == win.windowNumber }) else {
          throw Problem("Missing test window")
        }
        let voice = root.appending(path: "reference.aiff")
        note(
          "Camera \(AVCaptureDevice.authorizationStatus(for:.video).rawValue), microphone \(AVCaptureDevice.authorizationStatus(for:.audio).rawValue), speech \(SFSpeechRecognizer.authorizationStatus().rawValue)"
        )
        if CommandLine.arguments.contains("--devices")
          || CommandLine.arguments.contains("--combined")
        {
          note("Requesting camera access")
          let cam = await AVCaptureDevice.requestAccess(for: .video)
          note("Camera granted = \(cam). Requesting microphone access")
          let mic = await AVCaptureDevice.requestAccess(for: .audio)
          note("Microphone granted = \(mic)")
          if mic || cam {
            do {
              try await capture(
                window, voice: voice, cam: cam, mic: mic,
                sound: CommandLine.arguments.contains("--combined"))
            } catch { note("Device failure: " + error.localizedDescription) }
          }
        }
        if CommandLine.arguments.contains("--sound") {
          do { try await capture(window, voice: voice, cam: false, mic: false, sound: true) } catch
          { note("System audio failure: " + error.localizedDescription) }
        }
        if CommandLine.arguments.contains("--speech") {
          note("Checking on-device speech recognition")
          do {
            let cues = try await Transcriber().run(voice, locale: "en-US") { _ in }
            let text = cues.map { $0.text.lowercased() }.joined(separator: " ")
            let hits = ["camera", "microphone", "screen", "recording", "test"].filter {
              text.contains($0)
            }.count
            note("Recognized \(hits)/5 reference words, \(cues.count) cues")
          } catch { note("Speech failure: " + error.localizedDescription) }
        }
      } catch { note(error.localizedDescription) }
      timer.invalidate()
      do {
        try FileManager.default.removeItem(at: files)
        note("Finished. Temporary media removed.")
      } catch { note("Cleanup failed") }
      exit(0)
    }
    app.run()
  }
  static func capture(_ window: SCWindow, voice: URL, cam: Bool, mic: Bool, sound: Bool)
    async throws
  {
    let r = Recorder()
    r.windows = [window]
    r.source = "w\(window.windowID)"
    r.mic = mic
    r.webcam = cam
    r.audio = sound
    r.includeTestAudio = sound
    r.delay = 0
    r.clicks = false
    r.pointer = false
    r.directory = files
    var result: URL?
    r.done = { url, _ in result = url }
    let player = try AVAudioPlayer(contentsOf: voice)
    player.volume = 0.16
    player.prepareToPlay()
    note("Camera \(cam) • microphone \(mic) • system audio \(sound)")
    await r.record()
    for _ in 0..<80 where r.phase == "Starting" { try await Task.sleep(for: .milliseconds(100)) }
    guard r.phase == "Recording" else { throw Problem(r.error ?? r.phase) }
    note("Recording for 5 seconds")
    if sound || mic { player.play() }
    try await Task.sleep(for: .seconds(5))
    player.stop()
    if (CommandLine.arguments.contains("--combined") || CommandLine.arguments.contains("--pause"))
      && sound
    {
      await r.stop(pause: true)
      for _ in 0..<150 where r.phase != "Paused" && r.busy {
        try await Task.sleep(for: .milliseconds(100))
      }
      guard r.phase == "Paused" else { throw Problem(r.error ?? r.phase) }
      note("Paused. Resuming in one second")
      try await Task.sleep(for: .seconds(1))
      await r.record()
      for _ in 0..<80 where r.phase == "Starting" { try await Task.sleep(for: .milliseconds(100)) }
      guard r.phase == "Recording" else { throw Problem(r.error ?? r.phase) }
      note("Recording after resume for 5 seconds")
      player.currentTime = 0
      player.play()
      try await Task.sleep(for: .seconds(5))
      player.stop()
    }
    await r.stop()
    for _ in 0..<150 where r.busy { try await Task.sleep(for: .milliseconds(100)) }
    guard let file = result else { throw Problem(r.error ?? r.phase) }
    let movie = AVURLAsset(url: file)
    let duration = try await movie.load(.duration).seconds
    note("Movie duration \(duration), overlays \(r.recordedLayers.count)")
    for face in r.recordedLayers {
      let asset = AVURLAsset(url: URL(fileURLWithPath: face.path))
      if !face.video {
        let reader = try AVAudioFile(forReading: URL(fileURLWithPath: face.path))
        let b = AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: 4096)!
        var n = 0
        var sum = 0.0
        while reader.framePosition < reader.length {
          try reader.read(into: b)
          guard b.frameLength > 0 else { break }
          for i in 0..<Int(b.frameLength) {
            let v = Double(b.floatChannelData![0][i])
            sum += v * v
            n += 1
          }
        }
        note(
          "Separate mic samples \(n), RMS \(sqrt(sum/Double(max(n,1)))*32768), offset \(face.start), trim \(face.trim)"
        )
        continue
      }
      let frame = try await AVAssetImageGenerator(asset: asset).image(at: stamp(1)).image
      let d = try await asset.load(.duration).seconds
      note(
        "Decoded webcam \(frame.width)x\(frame.height), duration \(d), offset \(face.start), trim \(face.trim), length \(face.length ?? -1)"
      )
    }
    let tracks = try await movie.loadTracks(withMediaType: .audio)
    note("Audio streams \(tracks.count)")
    for t in tracks {
      let reader = try AVAssetReader(asset: movie)
      let output = AVAssetReaderTrackOutput(
        track: t,
        outputSettings: [
          AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
          AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
      reader.add(output)
      guard reader.startReading() else { throw Problem("Cannot read audio") }
      var total = 0.0
      var n = 0
      while let sample = output.copyNextSampleBuffer(),
        let block = CMSampleBufferGetDataBuffer(sample)
      {
        let length = CMBlockBufferGetDataLength(block)
        var data = [Int16](repeating: 0, count: length / 2)
        let status = data.withUnsafeMutableBytes {
          CMBlockBufferCopyDataBytes(
            block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
        }
        if status == noErr {
          for v in data {
            total += Double(v) * Double(v)
            n += 1
          }
        }
      }
      note("Audio samples \(n) RMS \(sqrt(total/Double(max(n,1))))")
    }
    if sound && CommandLine.arguments.contains("--speech") {
      note("Transcribing test audio from recorded movie")
      do {
        let cues = try await Transcriber().run(
          file, locale: "en-US", segmentStarts: r.segmentStarts
        ) { _ in }
        let words = cues.map { $0.text.lowercased() }.joined(separator: " ")
        let matches = ["camera", "microphone", "screen", "recording", "test"].filter {
          words.contains($0)
        }.count
        for (i, start) in r.segmentStarts.enumerated() {
          let end = i + 1 < r.segmentStarts.count ? r.segmentStarts[i + 1] : duration
          let section = cues.filter { $0.start >= start && $0.start < end }.map {
            $0.text.lowercased()
          }.joined(separator: " ")
          let hits = ["camera", "microphone", "screen", "recording", "test"].filter {
            section.contains($0)
          }.count
          note("Segment \(i+1) identified \(hits)/5")
        }
        note("Recorded reference words \(matches)/5, cues \(cues.count)")
        let p = Project(
          path: file.path, clips: [Span(start: 0, end: duration)], layers: r.recordedLayers,
          captions: cues)
        let render = try Render(p)
        let job = try render.exporter(false)
        let out = files.appending(path: "\(UUID()).mp4")
        try await job.export(to: out, as: .mp4)
        let check = AVURLAsset(url: out)
        let d = try await check.load(.duration).seconds
        note("Combined export duration \(d), SRT nonempty \(!p.srt.isEmpty)")
      } catch { note("Recorded speech/export error: " + error.localizedDescription) }
    }
    if let error = r.error { note("Recorder warning: " + error) }
  }
}
