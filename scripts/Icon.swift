import AppKit

let folder = URL(fileURLWithPath: ".build/Macri.iconset")
guard let art = NSImage(contentsOf: URL(fileURLWithPath: "assets/icon.svg")) else {
  fatalError("assets/icon.svg is missing or not readable")
}
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for edge in [16, 32, 128, 256, 512] {
  for factor in [1, 2] {
    let n = edge * factor
    let bmp = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bmp)
    art.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
    let name = "icon_\(edge)x\(edge)" + (factor == 2 ? "@2x" : "") + ".png"
    try bmp.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
  }
}
func block(_ tag: String, _ data: Data) -> Data {
  var length = UInt32(data.count + 8).bigEndian
  return Data(tag.utf8) + Data(bytes: &length, count: 4) + data
}
var icons = Data()
for (tag, name) in [
  ("icp4", "16x16"), ("icp5", "32x32"), ("icp6", "32x32@2x"), ("ic07", "128x128"),
  ("ic08", "256x256"), ("ic09", "512x512"), ("ic10", "512x512@2x"), ("ic11", "16x16@2x"),
  ("ic12", "32x32@2x"), ("ic13", "128x128@2x"), ("ic14", "256x256@2x"),
] {
  icons += block(tag, try Data(contentsOf: folder.appending(path: "icon_\(name).png")))
}
try block("icns", icons).write(
  to: URL(fileURLWithPath: "dist/Macri.app/Contents/Resources/Macri.icns"))
