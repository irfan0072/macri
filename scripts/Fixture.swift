import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let win = NSWindow(
  contentRect: NSRect(x: 110, y: 200, width: 680, height: 380), styleMask: [.titled],
  backing: .buffered, defer: false)
win.title = "Macru disposable test pattern"
win.backgroundColor = .systemTeal
let text = NSTextField(labelWithString: "Macru")
text.textColor = .white
text.frame = NSRect(x: 45, y: 150, width: 590, height: 74)
text.font = .monospacedSystemFont(ofSize: 32, weight: .bold)
win.contentView?.addSubview(text)
win.orderFrontRegardless()
try "\(getpid()) \(win.windowNumber)".write(
  to: root.appending(path: "fixture"), atomically: true, encoding: .utf8)
let t = CACurrentMediaTime()
Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { _ in
  let d = CACurrentMediaTime() - t
  text.stringValue = String(format: "Macru • Window test %.2f", d)
  if d > 90 || FileManager.default.fileExists(atPath: root.appending(path: "report").path) {
    exit(0)
  }
}
app.run()
