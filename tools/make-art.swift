// Renders RapShot's artwork. Run: swift tools/make-art.swift <output-dir>
//   icon_1024.png          app icon master (1024×1024)
//   dmg-background.png     DMG window background (660×400 pt @1x)
//   dmg-background@2x.png  same @2x
import AppKit

let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func srgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

/// Draws into a top-left-origin context of `size` pixels and writes a PNG.
func render(_ name: String, width: Int, height: Int, dpi: CGFloat = 72, _ draw: (CGContext) -> Void) {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    draw(ctx)
    NSGraphicsContext.restoreGraphicsState()
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    rep.size = CGSize(width: CGFloat(width) * 72 / dpi, height: CGFloat(height) * 72 / dpi)
    try! rep.representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent(name))
    print("wrote \(name)")
}

/// Same tapered arrow shape the editor draws.
func arrowPath(from s: CGPoint, to e: CGPoint, width w: CGFloat) -> CGPath {
    let length = hypot(e.x - s.x, e.y - s.y)
    let headLength = min(length * 0.6, w * 3.2 + 6)
    let headHalf = headLength * 0.62, neckHalf = w * 0.55, tailHalf = w * 0.22
    let shaft = length - headLength
    let p = CGMutablePath()
    p.move(to: CGPoint(x: 0, y: -tailHalf))
    p.addLine(to: CGPoint(x: shaft, y: -neckHalf))
    p.addLine(to: CGPoint(x: shaft - headLength * 0.12, y: -headHalf))
    p.addLine(to: CGPoint(x: length, y: 0))
    p.addLine(to: CGPoint(x: shaft - headLength * 0.12, y: headHalf))
    p.addLine(to: CGPoint(x: shaft, y: neckHalf))
    p.addLine(to: CGPoint(x: 0, y: tailHalf))
    p.addArc(center: .zero, radius: tailHalf, startAngle: .pi / 2, endAngle: 3 * .pi / 2, clockwise: false)
    p.closeSubpath()
    var t = CGAffineTransform(translationX: s.x, y: s.y).rotated(by: atan2(e.y - s.y, e.x - s.x))
    return p.copy(using: &t)!
}

func roundedFont(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
}

// MARK: - App icon

render("icon_1024.png", width: 1024, height: 1024) { ctx in
    // macOS icon grid: 824×824 body centred, ~185 corner radius.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Drop shadow under the tile
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: srgb(0x000000, 0.35))
    ctx.addPath(shape); ctx.setFillColor(srgb(0x1E2440)); ctx.fillPath()
    ctx.restoreGState()

    // Navy gradient body
    ctx.saveGState()
    ctx.addPath(shape); ctx.clip()
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                          colors: [srgb(0x313B70), srgb(0x1B2142), srgb(0x12162C)] as CFArray,
                          locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
    // soft top sheen
    let sheen = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                           colors: [srgb(0xFFFFFF, 0.10), srgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 480), options: [])
    ctx.restoreGState()

    // Inner hairline
    ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 2, dy: 2), cornerWidth: 183, cornerHeight: 183, transform: nil))
    ctx.setStrokeColor(srgb(0xFFFFFF, 0.12)); ctx.setLineWidth(4); ctx.strokePath()

    // Viewfinder brackets
    let a: CGFloat = 228, b: CGFloat = 796, arm: CGFloat = 132
    let brackets = CGMutablePath()
    brackets.move(to: CGPoint(x: a, y: a + arm)); brackets.addLine(to: CGPoint(x: a, y: a)); brackets.addLine(to: CGPoint(x: a + arm, y: a))
    brackets.move(to: CGPoint(x: b - arm, y: a)); brackets.addLine(to: CGPoint(x: b, y: a)); brackets.addLine(to: CGPoint(x: b, y: a + arm))
    brackets.move(to: CGPoint(x: a, y: b - arm)); brackets.addLine(to: CGPoint(x: a, y: b)); brackets.addLine(to: CGPoint(x: a + arm, y: b))
    brackets.move(to: CGPoint(x: b - arm, y: b)); brackets.addLine(to: CGPoint(x: b, y: b)); brackets.addLine(to: CGPoint(x: b, y: b - arm))
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 18, color: srgb(0x8FA2FF, 0.45))
    ctx.addPath(brackets)
    ctx.setStrokeColor(srgb(0xFFFFFF)); ctx.setLineWidth(42)
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // "RAP"
    let text = "RAP" as NSString
    let attrs: [NSAttributedString.Key: Any] = [
        .font: roundedFont(232, .black),
        .foregroundColor: NSColor.white,
        .kern: 6,
    ]
    let size = text.size(withAttributes: attrs)
    let textOrigin = CGPoint(x: 512 - size.width / 2, y: 588 - size.height / 2)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: srgb(0x000000, 0.35))
    text.draw(at: textOrigin, withAttributes: attrs)
    ctx.restoreGState()

    // Red annotation arrow pointing at the word
    let arrow = arrowPath(from: CGPoint(x: 728, y: 284), to: CGPoint(x: 550, y: 458), width: 36)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 16, color: srgb(0x000000, 0.45))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setLineJoin(.round)
    ctx.addPath(arrow); ctx.setStrokeColor(srgb(0xFFFFFF)); ctx.setLineWidth(12); ctx.strokePath()
    ctx.addPath(arrow); ctx.setFillColor(srgb(0xFF3B30)); ctx.fillPath()
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

// MARK: - DMG background (660×400 pt)

for scale in [1, 2] {
    let s = CGFloat(scale)
    render(scale == 1 ? "dmg-background.png" : "dmg-background@2x.png",
           width: 660 * scale, height: 400 * scale, dpi: 72 * s) { ctx in
        ctx.scaleBy(x: s, y: s)
        let bg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                            colors: [srgb(0xF7F8FC), srgb(0xE9ECF5)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(bg, start: .zero, end: CGPoint(x: 0, y: 400), options: [])

        // Arrow between the app (x 170) and Applications (x 490), icons centred at y 190.
        let arrow = arrowPath(from: CGPoint(x: 262, y: 190), to: CGPoint(x: 398, y: 190), width: 12)
        ctx.addPath(arrow); ctx.setFillColor(srgb(0xFF3B30)); ctx.fillPath()

        let title = "Drag RapShot into Applications" as NSString
        let tAttrs: [NSAttributedString.Key: Any] = [.font: roundedFont(17, .semibold), .foregroundColor: NSColor(srgbRed: 0.12, green: 0.14, blue: 0.25, alpha: 1)]
        let tSize = title.size(withAttributes: tAttrs)
        title.draw(at: CGPoint(x: 330 - tSize.width / 2, y: 300), withAttributes: tAttrs)

        let sub = "Then open it from Applications. ⌘⇧4 to capture, Esc to copy." as NSString
        let sAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor(srgbRed: 0.35, green: 0.38, blue: 0.48, alpha: 1)]
        let sSize = sub.size(withAttributes: sAttrs)
        sub.draw(at: CGPoint(x: 330 - sSize.width / 2, y: 328), withAttributes: sAttrs)
    }
}
