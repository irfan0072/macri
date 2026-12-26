import SwiftUI

/// One stop of a short guided tour.
struct TourStop: Equatable {
  let id: String
  let title: String
  let text: String
  static let editor = [
    TourStop(
      id: "preview", title: "This is your video",
      text: "Everything you change shows here at once. Your original recording is never changed."),
    TourStop(
      id: "tools", title: "Pick what to change",
      text: "Style, zoom, drawings, camera, captions and sound. Each button opens its own settings."),
    TourStop(
      id: "timeline", title: "Cut and arrange",
      text: "Drag the ends of the strip to trim. Click a colored bar to edit it. Space plays the video."),
    TourStop(
      id: "export", title: "Save when it looks right",
      text: "Export makes a video file or a GIF you can send to anyone. Edits save by themselves."),
  ]
}
struct TourKey: PreferenceKey {
  static let defaultValue = [String: Anchor<CGRect>]()
  static func reduce(
    value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]
  ) {
    value.merge(nextValue()) { $1 }
  }
}
extension View {
  func tourStop(_ id: String) -> some View {
    anchorPreference(key: TourKey.self, value: .bounds) { [id: $0] }
  }
}
struct TourCard: View {
  let stop: TourStop
  let index: Int
  let count: Int
  let next: () -> Void
  let skip: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(stop.title).font(.system(size: 16, weight: .bold))
      Text(stop.text).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8))
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 6) {
        ForEach(0..<count, id: \.self) { i in
          Capsule().fill(i == index ? accent : .white.opacity(0.25)).frame(
            width: i == index ? 16 : 6, height: 6)
        }
        Spacer()
        if index < count - 1 {
          Button("Skip", action: skip).buttonStyle(PillStyle(fill: .clear)).keyboardShortcut(
            .cancelAction)
        }
        Button(index == count - 1 ? "Got it" : "Next", action: next)
          .buttonStyle(PillStyle(fill: accent)).keyboardShortcut(.defaultAction)
      }.padding(.top, 4)
    }.foregroundStyle(.white).padding(18).frame(width: 340)
      .accessibilityElement(children: .contain).accessibilityLabel("Tour, step \(index + 1) of \(count)")
  }
}
/// Dims the window, leaves the current part clear and explains it.
struct TourOverlay: View {
  let stops: [TourStop]
  let anchors: [String: Anchor<CGRect>]
  @Binding var running: Bool
  @State private var index = 0
  static func place(_ hole: CGRect, card: CGSize, in area: CGSize) -> CGPoint {
    let gap = 16.0
    func clampX(_ x: Double) -> Double {
      min(max(card.width / 2 + gap, x), area.width - card.width / 2 - gap)
    }
    func clampY(_ y: Double) -> Double {
      min(max(card.height / 2 + gap, y), area.height - card.height / 2 - gap)
    }
    if hole.minY > card.height + gap * 2 {
      return CGPoint(x: clampX(hole.midX), y: hole.minY - gap - card.height / 2)
    }
    if hole.minX > card.width + gap * 2 {
      return CGPoint(x: hole.minX - gap - card.width / 2, y: clampY(hole.midY))
    }
    if area.height - hole.maxY > card.height + gap * 2 {
      return CGPoint(x: clampX(hole.midX), y: hole.maxY + gap + card.height / 2)
    }
    if area.width - hole.maxX > card.width + gap * 2 {
      return CGPoint(x: hole.maxX + gap + card.width / 2, y: clampY(hole.midY))
    }
    return CGPoint(x: clampX(hole.midX), y: clampY(hole.midY))
  }
  var body: some View {
    GeometryReader { geo in
      let stop = stops[min(index, stops.count - 1)]
      let hole = (anchors[stop.id].map { geo[$0] } ?? .zero).insetBy(dx: -6, dy: -6)
      ZStack(alignment: .topLeading) {
        // A cutout instead of a path, so the clear part moves together with its outline.
        Color.black.opacity(0.62).overlay(alignment: .topLeading) {
          RoundedRectangle(cornerRadius: 16)
            .frame(width: max(0, hole.width), height: max(0, hole.height))
            .offset(x: hole.minX, y: hole.minY).blendMode(.destinationOut)
        }.compositingGroup()
          .contentShape(Rectangle()).onTapGesture {}
        RoundedRectangle(cornerRadius: 16).stroke(accent, lineWidth: 2)
          .frame(width: max(0, hole.width), height: max(0, hole.height))
          .offset(x: hole.minX, y: hole.minY).allowsHitTesting(false)
        TourCard(
          stop: stop, index: index, count: stops.count,
          next: {
            if index == stops.count - 1 {
              running = false
            } else {
              withAnimation(.snappy) { index += 1 }
            }
          }, skip: { running = false }
        ).glass(20).position(
          Self.place(hole, card: CGSize(width: 340, height: 170), in: geo.size))
      }
    }.ignoresSafeArea()
  }
}
