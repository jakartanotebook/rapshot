import AppKit
import ImageIO

/// The captured image, kept only in memory.
final class CaptureDocument {
    let image: CGImage
    /// Pixels per point (2 on Retina).
    let scale: CGFloat
    let capturedAt = Date()
    /// Set when the image was opened from a file (Finder) rather than captured.
    var sourceURL: URL?

    var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }
    var pointSize: CGSize { CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale) }

    /// Whole image pixelated once; pixelate annotations just reveal parts of it.
    lazy var pixelated: CGImage? = Pixelator.pixelate(image, blockSize: max(10, 10 * scale))

    init(image: CGImage, scale: CGFloat) {
        self.image = image
        self.scale = max(1, scale)
    }
}

/// Runs the system's interactive selection (`screencapture -i`) into a temp file,
/// reads it into memory and deletes the file straight away.
final class CaptureService {
    var onCapture: ((CaptureDocument) -> Void)?
    private var isCapturing = false

    func captureArea() {
        guard !isCapturing else { return }
        isCapturing = true

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rapshot-\(UUID().uuidString).png")
        let fallbackScale = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }?
            .backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            // -i interactive (drag an area; Space toggles window mode; Esc cancels)
            // -x no sound
            process.arguments = ["-i", "-x", url.path]
            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                NSLog("RapShot: screencapture failed: \(error)")
            }

            let data = try? Data(contentsOf: url)
            try? FileManager.default.removeItem(at: url)

            DispatchQueue.main.async {
                guard let self else { return }
                self.isCapturing = false
                guard let data, let doc = Self.makeDocument(from: data, fallbackScale: fallbackScale) else {
                    return // cancelled
                }
                self.onCapture?(doc)
            }
        }
    }

    static func loadDocument(at url: URL) -> CaptureDocument? {
        guard let data = try? Data(contentsOf: url),
              let doc = makeDocument(from: data, fallbackScale: NSScreen.main?.backingScaleFactor ?? 2) else { return nil }
        doc.sourceURL = url
        return doc
    }

    private static func makeDocument(from data: Data, fallbackScale: CGFloat) -> CaptureDocument? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              var image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        // Camera photos carry their rotation as EXIF orientation: apply it.
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let orientation = props[kCGImagePropertyOrientation] as? Int, orientation != 1,
           let rotated = CGImageSourceCreateThumbnailAtIndex(source, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: max(image.width, image.height),
           ] as CFDictionary) {
            image = rotated
        }
        var scale = fallbackScale
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let dpi = props[kCGImagePropertyDPIWidth] as? Double, dpi > 0 {
            scale = CGFloat(dpi / 72.0)
        }
        return CaptureDocument(image: image, scale: scale)
    }
}

enum Pixelator {
    static func pixelate(_ image: CGImage, blockSize: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let filter = CIFilter(name: "CIPixellate") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(blockSize, forKey: kCIInputScaleKey)
        filter.setValue(CIVector(x: 0, y: 0), forKey: kCIInputCenterKey)
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        return context.createCGImage(output, from: input.extent)
    }
}
