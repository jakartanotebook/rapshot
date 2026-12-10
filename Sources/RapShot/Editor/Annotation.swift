import AppKit

enum Tool: String, CaseIterable {
    case arrow, rect, text, highlight, pixelate, step
    /// Select and copy text found in the capture (not an annotation).
    case ocr

    var title: String {
        switch self {
        case .arrow: "Arrow (A)"
        case .rect: "Box (R)"
        case .text: "Text (T)"
        case .highlight: "Highlighter (H)"
        case .pixelate: "Pixelate (B)"
        case .step: "Numbered step (N)"
        case .ocr: "Select text to copy (O)"
        }
    }

    var symbol: String {
        switch self {
        case .arrow: "arrow.up.right"
        case .rect: "rectangle"
        case .text: "textformat"
        case .highlight: "highlighter"
        case .pixelate: "checkerboard.rectangle"
        case .step: "1.circle"
        case .ocr: "text.viewfinder"
        }
    }

    var shortcut: Character {
        switch self {
        case .arrow: "a"
        case .rect: "r"
        case .text: "t"
        case .highlight: "h"
        case .pixelate: "b"
        case .step: "n"
        case .ocr: "o"
        }
    }
}

enum StrokeSize: Int, CaseIterable {
    case small, medium, large

    /// All in points; multiplied by the capture scale to get image pixels.
    var lineWidth: CGFloat { [3, 5, 8][rawValue] }
    var fontSize: CGFloat { [16, 22, 30][rawValue] }
    var stepRadius: CGFloat { [11, 14, 18][rawValue] }
    var label: String { ["S", "M", "L"][rawValue] }
}

enum ArrowStyle: Int, CaseIterable {
    /// Straight line with a triangular head (default).
    case simple
    /// Filled shape that tapers from a thin tail to a wide head.
    case tapered

    var title: String {
        switch self {
        case .simple: "Simple arrow"
        case .tapered: "Tapered arrow"
        }
    }
}

enum Palette {
    static let colors: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1), // red
        NSColor(srgbRed: 1.00, green: 0.80, blue: 0.00, alpha: 1), // yellow
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1), // green
        NSColor(srgbRed: 0.00, green: 0.48, blue: 1.00, alpha: 1), // blue
        NSColor(srgbRed: 0.00, green: 0.00, blue: 0.00, alpha: 1), // black
        NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1), // white
    ]

    static func isLight(_ color: NSColor) -> Bool {
        guard let c = color.usingColorSpace(.sRGB) else { return false }
        let luminance = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
        return luminance > 0.65
    }

    /// Outline colour that contrasts with `color`.
    static func contrast(for color: NSColor) -> NSColor { isLight(color) ? .black : .white }
}

/// All geometry is in image **pixel** coordinates, origin top-left.
struct Annotation: Identifiable {
    let id = UUID()
    var kind: Kind
    var color: NSColor
    var size: StrokeSize
    /// Pixels per point of the capture, so sizes look the same on Retina and non-Retina.
    var scale: CGFloat
    /// Only used by `.arrow`.
    var arrowStyle: ArrowStyle = .simple

    enum Kind {
        case arrow(start: CGPoint, end: CGPoint)
        case rect(CGRect)
        case highlight(CGRect)
        case pixelate(CGRect)
        case text(origin: CGPoint, string: String)
        case step(center: CGPoint)
    }

    var lineWidth: CGFloat { size.lineWidth * scale }
    var fontSize: CGFloat { size.fontSize * scale }
    var stepRadius: CGFloat { size.stepRadius * scale }

    var isBoxLike: Bool {
        switch kind {
        case .rect, .highlight, .pixelate: true
        default: false
        }
    }

    var boxRect: CGRect? {
        switch kind {
        case .rect(let r), .highlight(let r), .pixelate(let r): r.standardized
        default: nil
        }
    }

    func withBox(_ r: CGRect) -> Annotation {
        var copy = self
        switch kind {
        case .rect: copy.kind = .rect(r)
        case .highlight: copy.kind = .highlight(r)
        case .pixelate: copy.kind = .pixelate(r)
        default: break
        }
        return copy
    }

    func translated(by d: CGVector) -> Annotation {
        var copy = self
        switch kind {
        case let .arrow(s, e):
            copy.kind = .arrow(start: s + d, end: e + d)
        case .rect(let r):
            copy.kind = .rect(r.offsetBy(dx: d.dx, dy: d.dy))
        case .highlight(let r):
            copy.kind = .highlight(r.offsetBy(dx: d.dx, dy: d.dy))
        case .pixelate(let r):
            copy.kind = .pixelate(r.offsetBy(dx: d.dx, dy: d.dy))
        case let .text(o, s):
            copy.kind = .text(origin: o + d, string: s)
        case .step(let c):
            copy.kind = .step(center: c + d)
        }
        return copy
    }

    // MARK: Text helpers

    var textAttributes: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: fontSize, weight: .bold), .foregroundColor: color]
    }

    var textBounds: CGRect? {
        guard case let .text(origin, string) = kind else { return nil }
        let measured = (string.isEmpty ? " " : string) as NSString
        let size = measured.boundingRect(with: CGSize(width: 100_000, height: 100_000),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading],
                                         attributes: textAttributes).size
        return CGRect(origin: origin, size: CGSize(width: ceil(size.width), height: ceil(size.height)))
    }

    // MARK: Hit testing

    /// `tolerance` is in image pixels.
    func hitTest(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        switch kind {
        case let .arrow(s, e):
            return distance(from: p, toSegment: s, e) <= max(lineWidth, tolerance)
        case .rect(let r):
            let r = r.standardized
            let pad = lineWidth / 2 + tolerance
            return r.insetBy(dx: -pad, dy: -pad).contains(p) && !r.insetBy(dx: pad, dy: pad).contains(p)
        case .highlight(let r), .pixelate(let r):
            return r.standardized.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(p)
        case .text:
            return textBounds?.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(p) ?? false
        case .step(let c):
            return hypot(p.x - c.x, p.y - c.y) <= stepRadius + tolerance / 2
        }
    }

    /// Bounding box for the selection outline.
    var bounds: CGRect {
        switch kind {
        case let .arrow(s, e):
            return CGRect(x: min(s.x, e.x), y: min(s.y, e.y), width: abs(s.x - e.x), height: abs(s.y - e.y))
        case .rect(let r), .highlight(let r), .pixelate(let r):
            return r.standardized
        case .text:
            return textBounds ?? .zero
        case .step(let c):
            return CGRect(x: c.x - stepRadius, y: c.y - stepRadius, width: stepRadius * 2, height: stepRadius * 2)
        }
    }
}

func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y
    let len2 = dx * dx + dy * dy
    guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
    return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
}

func + (p: CGPoint, v: CGVector) -> CGPoint { CGPoint(x: p.x + v.dx, y: p.y + v.dy) }
func - (a: CGPoint, b: CGPoint) -> CGVector { CGVector(dx: a.x - b.x, dy: a.y - b.y) }
