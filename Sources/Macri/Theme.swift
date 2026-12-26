import SwiftUI

let accent = Color(red: 0.52, green: 0.46, blue: 1)
enum Theme {
  static let back = Color(red: 0.075, green: 0.075, blue: 0.09)
  static let panel = Color(red: 0.11, green: 0.11, blue: 0.13)
  static let raised = Color.white.opacity(0.07)
  static let line = Color.white.opacity(0.09)
}
func hexColor(_ v: Int) -> Color {
  Color(
    .sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255,
    blue: Double(v & 255) / 255)
}
func hexValue(_ c: Color) -> Int {
  let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
  func part(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
  return part(n.redComponent) << 16 | part(n.greenComponent) << 8 | part(n.blueComponent)
}
let inkNames = ["Red", "Orange", "Yellow", "Green", "Blue", "Purple", "White", "Black"]
let inks = [0xff3b30, 0xff9500, 0xffd60a, 0x34c759, 0x0a84ff, 0xbf5af2, 0xffffff, 0x000000]

// MARK: Glass

/// Blurs what is behind the window. Used before macOS 26, which has its own glass.
struct Frost: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let v = NSVisualEffectView()
    v.material = .hudWindow
    v.blendingMode = .behindWindow
    v.state = .active
    return v
  }
  func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
extension View {
  /// Glass for things that float over other content.
  @ViewBuilder func glass(_ radius: Double, floating: Bool = false) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    // Xcode 16 does not know the glass effect, so it always builds the fallback.
    #if compiler(>=6.2)
      if #available(macOS 26, *) {
        glassEffect(.regular.tint(.black.opacity(0.45)), in: shape)
          .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 0.5).allowsHitTesting(false))
      } else {
        frosted(shape, floating)
      }
    #else
      frosted(shape, floating)
    #endif
  }
  private func frosted(_ shape: RoundedRectangle, _ floating: Bool) -> some View {
    background {
      ZStack {
        if floating { Frost() } else { Rectangle().fill(.regularMaterial) }
        Color.black.opacity(0.35)
      }.clipShape(shape)
    }.overlay(shape.stroke(.white.opacity(0.16), lineWidth: 0.7).allowsHitTesting(false))
  }
  /// A light translucent pane. It never blurs video, so playback stays cheap.
  func pane(_ radius: Double = 18) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    return background(.white.opacity(0.055), in: shape)
      .overlay(
        shape.stroke(
          LinearGradient(
            colors: [.white.opacity(0.2), .white.opacity(0.05)], startPoint: .top,
            endPoint: .bottom), lineWidth: 0.7
        ).allowsHitTesting(false))
  }
}
/// Soft color behind the panes.
struct Backdrop: View {
  var colors = [accent, Color(red: 0.95, green: 0.45, blue: 0.65)]
  var body: some View {
    ZStack {
      Theme.back
      RadialGradient(
        colors: [colors[0].opacity(0.3), .clear], center: .topLeading, startRadius: 0,
        endRadius: 760)
      RadialGradient(
        colors: [colors[1].opacity(0.2), .clear], center: .bottomTrailing, startRadius: 0,
        endRadius: 820)
    }.ignoresSafeArea()
  }
}

struct PillStyle: ButtonStyle {
  var active = false
  var fill: Color = Theme.raised
  @Environment(\.isEnabled) private var enabled
  @State private var hover = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13, weight: .medium))
      .lineLimit(1).fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 12).padding(.vertical, 7)
      .background(active ? accent.opacity(0.32) : fill, in: RoundedRectangle(cornerRadius: 9))
      .overlay(
        RoundedRectangle(cornerRadius: 9).fill(
          .white.opacity(configuration.isPressed ? 0.12 : hover && enabled ? 0.06 : 0)))
      .overlay(
        RoundedRectangle(cornerRadius: 9).stroke(active ? accent : .clear, lineWidth: 1))
      .opacity(enabled ? 1 : 0.4).contentShape(Rectangle()).onHover { hover = $0 }
  }
}
struct IconStyle: ButtonStyle {
  var active = false
  var size = 30.0
  @Environment(\.isEnabled) private var enabled
  @State private var hover = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: size * 0.47, weight: .medium))
      .foregroundStyle(active ? .white : .white.opacity(0.85))
      .frame(width: size, height: size)
      .background(
        active ? accent : .white.opacity(configuration.isPressed ? 0.18 : hover && enabled ? 0.1 : 0),
        in: RoundedRectangle(cornerRadius: size * 0.27)
      )
      .opacity(enabled ? 1 : 0.35).contentShape(Rectangle()).onHover { hover = $0 }
  }
}
struct Card<Content: View>: View {
  var title: String?
  /// Rarely used cards start closed and remember their state.
  private let folds: Bool
  @AppStorage private var open: Bool
  @ViewBuilder var content: Content
  init(title: String? = nil, folds: Bool = false, @ViewBuilder content: () -> Content) {
    self.title = title
    self.folds = folds
    _open = AppStorage(wrappedValue: !folds, "card." + (title ?? ""))
    self.content = content()
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let title, folds {
        Button {
          withAnimation(.snappy(duration: 0.2)) { open.toggle() }
        } label: {
          HStack {
            Text(title)
            Spacer()
            Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0))
          }.font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(open ? "Open" : "Closed")
      } else if let title {
        Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
      }
      if open || !folds { content }
    }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
      .background(Theme.raised.opacity(0.75), in: RoundedRectangle(cornerRadius: 13))
  }
}
enum Unit {
  case percent, seconds, times, points
  func text(_ v: Double) -> String {
    switch self {
    case .percent: "\(Int((v * 100).rounded()))%"
    case .seconds: String(format: "%.1f s", v)
    case .times: String(format: "%.1f×", v)
    case .points: "\(Int((v * 1000).rounded()))"
    }
  }
}
struct Dial: View {
  let name: String
  @Binding var value: Double
  let range: ClosedRange<Double>
  var unit = Unit.percent
  var body: some View {
    VStack(spacing: 3) {
      HStack {
        Text(name)
        Spacer()
        Text(unit.text(value)).monospacedDigit().foregroundStyle(.secondary)
      }.font(.system(size: 12))
      Slider(value: $value, in: range).controlSize(.small).labelsHidden()
        .accessibilityLabel(name).accessibilityValue(unit.text(value))
    }
  }
}
struct Swatches: View {
  @Binding var value: Int
  var size = 20.0
  var body: some View {
    HStack(spacing: 7) {
      ForEach(Array(zip(inks, inkNames)), id: \.0) { ink, name in
        Button {
          value = ink
        } label: {
          Circle().fill(hexColor(ink)).frame(width: size, height: size)
            .overlay(Circle().stroke(.white.opacity(0.3), lineWidth: 0.5))
            .padding(2.5)
            .overlay(Circle().stroke(value == ink ? .white : .clear, lineWidth: 1.5))
        }.buttonStyle(.plain).accessibilityLabel(name)
      }
    }
  }
}
struct Toast: View {
  let text: String
  let close: () -> Void
  var body: some View {
    HStack(spacing: 12) {
      Text(text).font(.system(size: 13))
      Button(action: close) { Image(systemName: "xmark") }.buttonStyle(IconStyle(size: 22))
        .accessibilityLabel("Dismiss")
    }.padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
      .glass(21)
  }
}
