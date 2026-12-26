import Foundation

@main struct Load {
  static func main() throws {
    let start = Date()
    var p = Project(
      path: "stress-test.mp4",
      clips: (0..<600).map { Span(start: Double($0 * 6), end: Double(($0 + 1) * 6)) })
    p.points = (0..<7200).reversed().map { Focus(t: Double($0) / 2, x: 0.5, y: 0.5) }
    p.cursor = (0..<216000).map { Focus(t: Double($0) / 60, x: Double($0 % 100) / 100, y: 0.6) }
    p.captions = (0..<1200).map {
      Caption(text: "test", start: Double($0 * 3), end: Double($0 * 3 + 2))
    }
    let data = try JSONEncoder().encode(p)
    let restored = try JSONDecoder().decode(Project.self, from: data)
    precondition(
      restored == p && restored.markers.count == 7200 && restored.timelineCaptions.count == 1200)
    let markers = restored.markers
    for i in 0..<216000 {
      let t = Double(i) / 60
      precondition(markers.indexBefore(t) == i / 30)
      precondition(restored.cursor?.position(t, smoothing: 0.5) != nil)
    }
    print(
      "PASS 1 h metadata, 600 cuts, 216000 positions, 7200 markers, 1200 captions", data.count,
      "bytes in", Date().timeIntervalSince(start), "seconds")
  }
}
