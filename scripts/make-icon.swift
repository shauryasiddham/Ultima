// Draws Ultima's app icon at every size macOS needs. Usage: swift scripts/make-icon.swift OUT.iconset
// Original artwork: a dark glass tile, a small "island" pill, and a glowing four-point sparkle.
import AppKit

let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func sparkle(center c: CGPoint, radius r: CGFloat, waist: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    let k = r * waist
    p.move(to: CGPoint(x: c.x, y: c.y + r))
    p.curve(to: CGPoint(x: c.x + r, y: c.y), controlPoint1: CGPoint(x: c.x + k, y: c.y + k), controlPoint2: CGPoint(x: c.x + k, y: c.y + k))
    p.curve(to: CGPoint(x: c.x, y: c.y - r), controlPoint1: CGPoint(x: c.x + k, y: c.y - k), controlPoint2: CGPoint(x: c.x + k, y: c.y - k))
    p.curve(to: CGPoint(x: c.x - r, y: c.y), controlPoint1: CGPoint(x: c.x - k, y: c.y - k), controlPoint2: CGPoint(x: c.x - k, y: c.y - k))
    p.curve(to: CGPoint(x: c.x, y: c.y + r), controlPoint1: CGPoint(x: c.x - k, y: c.y + k), controlPoint2: CGPoint(x: c.x - k, y: c.y + k))
    p.close()
    return p
}

func draw(size: CGFloat) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = size / 1024
    // Apple's grid: an 824 pt tile centred in 1024, corner radius ≈ 185.
    let tile = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s)

    // Soft drop shadow under the tile.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    shadow.set()
    color(0x0E0E1C).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [color(0x23234A), color(0x0D0D1E)])?.draw(in: tile, angle: -90)
    // Violet glow behind the sparkle.
    NSGradient(colors: [color(0x7C5CFF, 0.55), color(0x7C5CFF, 0)])?
        .draw(fromCenter: CGPoint(x: 512 * s, y: 440 * s), radius: 0,
              toCenter: CGPoint(x: 512 * s, y: 440 * s), radius: 360 * s, options: [])
    // Island pill near the top.
    let pill = CGRect(x: 362 * s, y: 742 * s, width: 300 * s, height: 84 * s)
    let pillPath = NSBezierPath(roundedRect: pill, xRadius: 42 * s, yRadius: 42 * s)
    NSColor.black.setFill()
    pillPath.fill()
    color(0xFFFFFF, 0.14).setStroke()
    pillPath.lineWidth = max(1, 3 * s)
    pillPath.stroke()
    color(0x34D399).setFill()
    NSBezierPath(ovalIn: CGRect(x: 600 * s, y: 772 * s, width: 24 * s, height: 24 * s)).fill()
    // Top sheen.
    NSGradient(colors: [color(0xFFFFFF, 0.10), color(0xFFFFFF, 0)])?
        .draw(in: CGRect(x: tile.minX, y: tile.midY, width: tile.width, height: tile.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    // Sparkle with a glow.
    let star = sparkle(center: CGPoint(x: 512 * s, y: 440 * s), radius: 230 * s, waist: 0.13)
    NSGraphicsContext.saveGraphicsState()
    let glow = NSShadow()
    glow.shadowColor = color(0xA78BFA, 0.9)
    glow.shadowBlurRadius = 60 * s
    glow.set()
    color(0xFFFFFF).setFill()
    star.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    star.addClip()
    NSGradient(colors: [color(0xFFFFFF), color(0xC4B5FD), color(0x8B5CF6)])?
        .draw(in: CGRect(x: 282 * s, y: 210 * s, width: 460 * s, height: 460 * s), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    // Small companion sparkle.
    color(0xFFFFFF, 0.9).setFill()
    sparkle(center: CGPoint(x: 700 * s, y: 600 * s), radius: 56 * s, waist: 0.14).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = CGFloat(base * scale)
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try draw(size: px)?.write(to: URL(fileURLWithPath: "\(out)/\(name)"))
    }
}
print("wrote \(out)")
