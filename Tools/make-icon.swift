// Renders the BibStudio app icon at every macOS size into an asset catalog.
// Usage: swift Tools/make-icon.swift <output .appiconset directory>
//
// A magnifying glass over a reference card, with BibTeX's "@" in the lens,
// on a warm yellow tile: finding and keeping your references.
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func withState(_ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    body()
    NSGraphicsContext.restoreGraphicsState()
}

func shadow(_ alpha: CGFloat, blur: CGFloat, dx: CGFloat = 0, dy: CGFloat) {
    let s = NSShadow()
    s.shadowColor = NSColor.black.withAlphaComponent(alpha)
    s.shadowBlurRadius = blur
    s.shadowOffset = NSSize(width: dx, height: dy)
    s.set()
}

func gradient(_ colors: [UInt32], _ locations: [CGFloat]? = nil) -> NSGradient {
    let cs = colors.map { color($0) }
    if let locations { return NSGradient(colors: cs, atLocations: locations, colorSpace: .sRGB)! }
    return NSGradient(colors: cs)!
}

func rotated(_ degrees: CGFloat, around p: CGPoint, _ body: () -> Void) {
    withState {
        let t = NSAffineTransform()
        t.translateX(by: p.x, yBy: p.y); t.rotate(byDegrees: degrees); t.translateX(by: -p.x, yBy: -p.y)
        t.concat()
        body()
    }
}

/// A heavy rounded "@" (SF Pro Rounded) as a path centred on a point.
func atPath(size: CGFloat, center: CGPoint) -> NSBezierPath {
    let base = NSFont.systemFont(ofSize: size, weight: .heavy)
    let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    var ch: UniChar = 0x40, g = CGGlyph()
    CTFontGetGlyphsForCharacters(font as CTFont, &ch, &g, 1)
    let path = NSBezierPath()
    if let cg = CTFontCreatePathForGlyph(font as CTFont, g, nil) {
        let b = cg.boundingBoxOfPath
        var t = CGAffineTransform(translationX: center.x - b.midX, y: center.y - b.midY)
        if let moved = cg.copy(using: &t) { path.append(NSBezierPath(cgPath: moved)) }
    }
    return path
}

let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

func drawTile() {
    withState {
        shadow(0.30, blur: 28, dy: -12)
        color(0xDD9420).setFill()
        tilePath.fill()
    }
    withState {
        tilePath.addClip()
        gradient([0xFFD36E, 0xF5B83D, 0xDD9420], [0, 0.5, 1]).draw(in: body, angle: -90)
        NSGradient(colors: [color(0xFFFFFF, 0.30), color(0xFFFFFF, 0)])!
            .draw(fromCenter: NSPoint(x: 512, y: 600), radius: 0, toCenter: NSPoint(x: 512, y: 600), radius: 460, options: [])
    }
}

/// The reference card: a red rule under the heading and lines of text.
func drawCard(detailed: Bool) {
    let card = CGRect(x: 190, y: 330, width: 520, height: 380)
    rotated(-6, around: CGPoint(x: card.midX, y: card.midY)) {
        let cp = NSBezierPath(roundedRect: card, xRadius: 24, yRadius: 24)
        withState {
            shadow(0.30, blur: 20, dy: -10)
            color(0xFFFEF8).setFill()
            cp.fill()
        }
        withState {
            cp.addClip()
            color(0xD94F3D).setFill()
            NSBezierPath(rect: CGRect(x: card.minX, y: card.maxY - 90, width: card.width, height: detailed ? 6 : 12)).fill()
            color(0x9AA6B8).setFill()
            // Fewer, thicker lines at small sizes.
            let widths: [CGFloat] = detailed ? [340, 400, 300, 360] : [340, 380]
            let gap: CGFloat = detailed ? 56 : 90, h: CGFloat = detailed ? 18 : 30
            for (i, w) in widths.enumerated() {
                NSBezierPath(roundedRect: CGRect(x: card.minX + 50, y: card.maxY - 150 - CGFloat(i) * gap, width: w, height: h), xRadius: h / 2, yRadius: h / 2).fill()
            }
        }
    }
}

/// The magnifying glass, with "@" magnified in the lens.
func drawMagnifier(detailed: Bool) {
    let c = CGPoint(x: 560, y: 520), r: CGFloat = 165
    // Handle, angled down to the right.
    let joint = CGPoint(x: c.x + r * 0.62, y: c.y - r * 0.62)
    rotated(-45, around: joint) {
        let handle = NSBezierPath(roundedRect: CGRect(x: joint.x, y: joint.y - 40, width: 270, height: 80), xRadius: 40, yRadius: 40)
        withState {
            shadow(0.35, blur: 14, dy: -8)
            color(0x2B2E35).setFill()
            handle.fill()
        }
        withState {
            handle.addClip()
            gradient([0x4A4F5C, 0x1B1D22]).draw(in: handle.bounds, angle: 90)
            if detailed {
                // A ferrule where the handle meets the rim.
                gradient([0xB0B6C2, 0x6C7280]).draw(in: CGRect(x: joint.x, y: joint.y - 40, width: 46, height: 80), angle: 90)
            }
        }
    }
    // Lens: frosted glass over the card, with the "@".
    let lensRect = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
    let lens = NSBezierPath(ovalIn: lensRect)
    withState {
        lens.addClip()
        color(0xFFFFFF, 0.55).setFill()
        lens.fill()
        color(0x2E3138).setFill()
        atPath(size: detailed ? 230 : 250, center: c).fill()
        NSGradient(colors: [color(0xFFFFFF, 0.45), color(0xFFFFFF, 0)])!.draw(in: CGRect(x: c.x - r, y: c.y, width: 2 * r, height: r), angle: -90)
    }
    let rim = NSBezierPath(ovalIn: lensRect)
    rim.lineWidth = 34
    withState {
        shadow(0.35, blur: 12, dy: -6)
        color(0x2B2E35).setStroke()
        rim.stroke()
    }
    if detailed {
        let hi = NSBezierPath(ovalIn: lensRect.insetBy(dx: -10, dy: -10))
        hi.lineWidth = 4
        color(0xFFFFFF, 0.25).setStroke()
        hi.stroke()
    }
}

/// Draws the icon in a 1024×1024 design space scaled to `px`.
func render(px: Int) -> Data {
    // At 16–32 px fine lines blur: the card gets fewer, thicker lines.
    let detailed = px > 32
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    drawTile()
    withState {
        tilePath.addClip()
        drawCard(detailed: detailed)
        drawMagnifier(detailed: detailed)
        // Soft sheen over the top of the tile.
        NSGradient(colors: [color(0xFFFFFF, 0.13), color(0xFFFFFF, 0)])!.draw(in: CGRect(x: 100, y: 690, width: 824, height: 234), angle: -90)
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
var images: [[String: String]] = []
for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
    try render(px: pt * scale).write(to: out.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(pt)x\(pt)", "scale": "\(scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("Contents.json"))
try Data(#"{"info":{"author":"xcode","version":1}}"#.utf8).write(to: out.deletingLastPathComponent().appendingPathComponent("Contents.json"))
print("wrote \(images.count) icons to \(out.path)")
