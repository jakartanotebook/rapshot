import AppKit

enum Exporter {
    /// Renders the capture + annotations at the capture's full pixel resolution.
    static func flatten(document doc: CaptureDocument, annotations: [Annotation]) -> CGImage? {
        let width = doc.image.width, height = doc.image.height
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let space = doc.image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? srgb
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        // Top-left origin, like the canvas.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        AnnotationRenderer.render(document: doc, annotations: annotations, in: ctx)
        NSGraphicsContext.restoreGraphicsState()

        return ctx.makeImage()
    }

    private static func bitmap(_ image: CGImage, pointSize: CGSize) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = pointSize // records 144 dpi for Retina captures
        return rep
    }

    static func pngData(_ image: CGImage, pointSize: CGSize) -> Data? {
        bitmap(image, pointSize: pointSize).representation(using: .png, properties: [:])
    }

    @discardableResult
    static func copyToClipboard(_ image: CGImage, pointSize: CGSize) -> Bool {
        let rep = bitmap(image, pointSize: pointSize)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.declareTypes([.png, .tiff], owner: nil)
        pb.setData(png, forType: .png)
        if let tiff = rep.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        return true
    }

    static func copyText(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    static func defaultFileName(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "RapShot \(f.string(from: date)).png"
    }
}
