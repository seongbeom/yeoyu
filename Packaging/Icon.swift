import AppKit

@main
enum Icon {
  // A plain activity chart for Finder. The app uses a native status symbol.
  static func drawChart() {
    let base = NSBezierPath(
      roundedRect: NSRect(x: 8, y: 9, width: 84, height: 84),
      xRadius: 19, yRadius: 19)
    NSColor(srgbRed: 0.13, green: 0.14, blue: 0.16, alpha: 1).setFill()
    base.fill()
    NSColor.white.setFill()
    for (index, height) in [CGFloat(21), 47, 33].enumerated() {
      NSBezierPath(
        roundedRect: NSRect(
          x: 26 + CGFloat(index) * 18, y: 28,
          width: 12, height: height), xRadius: 3.5, yRadius: 3.5
      ).fill()
    }
  }

  static func main() throws {
    for size in [16, 32, 128, 256, 512] {
      for scale in [1, 2] {
        let side = size * scale
        let bitmap = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let factor = CGFloat(side) / 100
        NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
        drawChart()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(
          to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name))
      }
    }
  }
}
