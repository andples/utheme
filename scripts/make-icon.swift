// Draws the app icon (three overlapping theme dots on a gradient squircle)
// into an .iconset folder for iconutil. Run on macOS: swift scripts/make-icon.swift out.iconset
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.1
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.11, blue: 0.18, alpha: 1),
                        NSColor(srgbRed: 0.20, green: 0.16, blue: 0.32, alpha: 1)])!.draw(in: shape, angle: 70)
    let colors = [NSColor(srgbRed: 0.97, green: 0.55, blue: 0.66, alpha: 1),
                  NSColor(srgbRed: 0.54, green: 0.71, blue: 0.98, alpha: 1),
                  NSColor(srgbRed: 0.65, green: 0.89, blue: 0.63, alpha: 1)]
    let r = rect.width * 0.24
    let cx = rect.midX, cy = rect.midY
    let centers = [CGPoint(x: cx - r * 0.75, y: cy - r * 0.45), CGPoint(x: cx + r * 0.75, y: cy - r * 0.45), CGPoint(x: cx, y: cy + r * 0.8)]
    for (i, c) in centers.enumerated() {
        let p = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        colors[i].withAlphaComponent(0.88).setFill()
        p.fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: out.appendingPathComponent("icon_\(name).png"))
}
