// Draws Earshot's app icon and writes Resources/AppIcon.icns.
// Run from the repository root: swift scripts/make-icon.swift
import AppKit

let output = URL(fileURLWithPath: "Resources/AppIcon.icns")
let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

/// The icon at `size` points: a rounded square with a blue-to-teal gradient and a white sound wave in a
/// speech bubble, the app's idea of "words you can hear".
func drawIcon(size: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        let inset = size * 0.1   // macOS icons leave a margin around the rounded square
        let body = rect.insetBy(dx: inset, dy: inset)
        let corner = body.width * 0.225
        let shape = NSBezierPath(roundedRect: body, xRadius: corner, yRadius: corner)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowOffset = NSSize(width: 0, height: -size * 0.012)
        shadow.shadowBlurRadius = size * 0.03
        shadow.set()
        NSColor.black.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGradient(colors: [NSColor(red: 0.20, green: 0.36, blue: 0.95, alpha: 1),
                            NSColor(red: 0.10, green: 0.72, blue: 0.78, alpha: 1)])!
            .draw(in: shape, angle: -60)

        // Speech bubble.
        let bubble = NSRect(x: body.minX + body.width * 0.17, y: body.minY + body.height * 0.27,
                            width: body.width * 0.66, height: body.height * 0.5)
        let bubblePath = NSBezierPath(roundedRect: bubble, xRadius: bubble.height * 0.32, yRadius: bubble.height * 0.32)
        let tail = NSBezierPath()
        tail.move(to: NSPoint(x: bubble.minX + bubble.width * 0.22, y: bubble.minY + 1))
        tail.line(to: NSPoint(x: bubble.minX + bubble.width * 0.12, y: bubble.minY - bubble.height * 0.22))
        tail.line(to: NSPoint(x: bubble.minX + bubble.width * 0.40, y: bubble.minY + 1))
        tail.close()
        NSColor.white.withAlphaComponent(0.96).setFill()
        bubblePath.fill()
        tail.fill()

        // Sound wave: rounded bars of varying height inside the bubble.
        let heights: [CGFloat] = [0.28, 0.55, 0.85, 0.6, 0.95, 0.5, 0.3]
        let barWidth = bubble.width * 0.065
        let gap = (bubble.width * 0.72 - barWidth * CGFloat(heights.count)) / CGFloat(heights.count - 1)
        var x = bubble.midX - bubble.width * 0.36
        let barColor = NSColor(red: 0.16, green: 0.45, blue: 0.90, alpha: 1)
        barColor.setFill()
        for height in heights {
            let barHeight = bubble.height * 0.62 * height
            let bar = NSRect(x: x, y: bubble.midY - barHeight / 2, width: barWidth, height: barHeight)
            NSBezierPath(roundedRect: bar, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
            x += barWidth + gap
        }
        return true
    }
}

func writePNG(_ image: NSImage, pixels: Int, to url: URL) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try writePNG(drawIcon(size: CGFloat(pixels)), pixels: pixels, to: iconset.appending(path: name))
    }
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(iconutil.terminationStatus == 0 ? "Wrote \(output.path)" : "iconutil failed")
