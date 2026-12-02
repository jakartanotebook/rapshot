import AppKit

/// Draws the capture and its annotations. The context must be in image-pixel
/// coordinates with a top-left origin (flipped), and `NSGraphicsContext.current`
/// must wrap it (flipped) so text can be drawn. Used for both the screen and export.
enum AnnotationRenderer {
    static func render(document doc: CaptureDocument, annotations: [Annotation],
                       hiding hiddenID: UUID? = nil, in ctx: CGContext) {
        let full = CGRect(origin: .zero, size: doc.pixelSize)
        drawImage(doc.image, in: full, ctx: ctx)

        var stepNumber = 0
        for a in annotations {
            if case .step = a.kind { stepNumber += 1 }
            if a.id == hiddenID { continue }
            draw(a, stepNumber: stepNumber, doc: doc, ctx: ctx)
        }
    }

    static func draw(_ a: Annotation, stepNumber: Int, doc: CaptureDocument, ctx: CGContext) {
        switch a.kind {
        case let .arrow(start, end): drawArrow(a, from: start, to: end, ctx: ctx)
        case .rect(let r): drawRect(a, r.standardized, ctx: ctx)
        case .highlight(let r): drawHighlight(a, r.standardized, ctx: ctx)
        case .pixelate(let r): drawPixelate(r.standardized, doc: doc, ctx: ctx)
        case .text: drawText(a, ctx: ctx)
        case .step(let c): drawStep(a, center: c, number: stepNumber, ctx: ctx)
        }
    }

    /// CGContext.draw(image) assumes a bottom-left origin; flip locally.
    static func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        ctx.restoreGState()
    }

    // MARK: - Shapes

    static func arrowPath(from s: CGPoint, to e: CGPoint, width w: CGFloat) -> CGPath? {
        let length = hypot(e.x - s.x, e.y - s.y)
        guard length > 1 else { return nil }
        let headLength = min(length * 0.6, w * 3.2 + 6)
        let headHalf = headLength * 0.62
        let neckHalf = w * 0.55
        let tailHalf = w * 0.22
        let shaft = length - headLength

        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: -tailHalf))
        path.addLine(to: CGPoint(x: shaft, y: -neckHalf))
        path.addLine(to: CGPoint(x: shaft - headLength * 0.12, y: -headHalf))
        path.addLine(to: CGPoint(x: length, y: 0))
        path.addLine(to: CGPoint(x: shaft - headLength * 0.12, y: headHalf))
        path.addLine(to: CGPoint(x: shaft, y: neckHalf))
        path.addLine(to: CGPoint(x: 0, y: tailHalf))
        path.addArc(center: .zero, radius: tailHalf, startAngle: .pi / 2, endAngle: 3 * .pi / 2, clockwise: false)
        path.closeSubpath()

        var transform = CGAffineTransform(translationX: s.x, y: s.y)
            .rotated(by: atan2(e.y - s.y, e.x - s.x))
        return path.copy(using: &transform)
    }

    /// Simple arrow: a straight shaft plus a triangular head, as one fillable outline.
    static func simpleArrowPath(from s: CGPoint, to e: CGPoint, width w: CGFloat) -> CGPath? {
        let length = hypot(e.x - s.x, e.y - s.y)
        guard length > 1 else { return nil }
        let headLength = min(length * 0.55, w * 2.6 + 12)
        let headHalf = max(headLength * 0.5, w * 1.3)
        let ux = (e.x - s.x) / length, uy = (e.y - s.y) / length
        let base = CGPoint(x: e.x - ux * headLength, y: e.y - uy * headLength)

        // Shaft stops inside the head so its round cap doesn't poke out of the tip.
        let shaftEnd = CGPoint(x: base.x + ux * headLength * 0.3, y: base.y + uy * headLength * 0.3)
        let shaft = CGMutablePath()
        shaft.move(to: s)
        shaft.addLine(to: shaftEnd)
        let shaftOutline = shaft.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 10)

        let head = CGMutablePath()
        head.move(to: e)
        head.addLine(to: CGPoint(x: base.x - uy * headHalf, y: base.y + ux * headHalf))
        head.addLine(to: CGPoint(x: base.x + uy * headHalf, y: base.y - ux * headHalf))
        head.closeSubpath()
        // Slightly rounded head corners.
        let roundedHead = head.copy(strokingWithWidth: max(1, w * 0.35), lineCap: .round, lineJoin: .round, miterLimit: 10)
            .union(head)

        return shaftOutline.union(roundedHead)
    }

    private static func withShadow(_ a: Annotation, ctx: CGContext, _ body: () -> Void) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -0.5 * a.scale), blur: 3 * a.scale,
                      color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private static func drawArrow(_ a: Annotation, from s: CGPoint, to e: CGPoint, ctx: CGContext) {
        if a.arrowStyle == .simple {
            guard let path = simpleArrowPath(from: s, to: e, width: a.lineWidth) else { return }
            withShadow(a, ctx: ctx) {
                ctx.addPath(path)
                ctx.setFillColor(a.color.cgColor)
                ctx.fillPath()
            }
            return
        }
        guard let path = arrowPath(from: s, to: e, width: a.lineWidth) else { return }
        withShadow(a, ctx: ctx) {
            ctx.setLineJoin(.round)
            ctx.addPath(path)
            ctx.setStrokeColor(Palette.contrast(for: a.color).withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(1.5 * a.scale)
            ctx.strokePath()
            ctx.addPath(path)
            ctx.setFillColor(a.color.cgColor)
            ctx.fillPath()
        }
    }

    private static func drawRect(_ a: Annotation, _ r: CGRect, ctx: CGContext) {
        guard r.width > 0, r.height > 0 else { return }
        let w = a.lineWidth
        let radius = min(w * 1.2, min(r.width, r.height) / 2)
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        withShadow(a, ctx: ctx) {
            ctx.addPath(path)
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(w)
            ctx.strokePath()
        }
    }

    private static func drawHighlight(_ a: Annotation, _ r: CGRect, ctx: CGContext) {
        // Plain translucent fill: works on light *and* dark UIs (multiply vanishes on dark mode).
        ctx.saveGState()
        ctx.setFillColor(a.color.withAlphaComponent(0.4).cgColor)
        ctx.fill(r)
        ctx.restoreGState()
    }

    private static func drawPixelate(_ r: CGRect, doc: CaptureDocument, ctx: CGContext) {
        guard let pixelated = doc.pixelated else { return }
        ctx.saveGState()
        ctx.clip(to: r)
        drawImage(pixelated, in: CGRect(origin: .zero, size: doc.pixelSize), ctx: ctx)
        ctx.restoreGState()
    }

    static func drawText(_ a: Annotation, ctx: CGContext) {
        guard case let .text(origin, string) = a.kind, !string.isEmpty else { return }
        let font = NSFont.systemFont(ofSize: a.fontSize, weight: .bold)
        let outline: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.clear,
            .strokeColor: Palette.contrast(for: a.color),
            .strokeWidth: 18, // % of font size; positive = outline only
        ]
        ctx.saveGState()
        ctx.setLineJoin(.round)
        withShadow(a, ctx: ctx) {
            (string as NSString).draw(at: origin, withAttributes: outline)
        }
        (string as NSString).draw(at: origin, withAttributes: a.textAttributes)
        ctx.restoreGState()
    }

    private static func drawStep(_ a: Annotation, center c: CGPoint, number: Int, ctx: CGContext) {
        let r = a.stepRadius
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        withShadow(a, ctx: ctx) {
            ctx.setFillColor(a.color.cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setStrokeColor(Palette.contrast(for: a.color).cgColor)
            ctx.setLineWidth(max(1.5, r * 0.12))
            ctx.strokeEllipse(in: circle.insetBy(dx: r * 0.06, dy: r * 0.06))
        }
        let label = "\(number)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: r * (number > 9 ? 0.95 : 1.15), weight: .heavy),
            .foregroundColor: Palette.contrast(for: a.color),
        ]
        let size = label.size(withAttributes: attrs)
        label.draw(at: CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2), withAttributes: attrs)
    }
}
