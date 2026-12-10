import AppKit
import Vision

/// Text found in a capture, word by word, in reading order.
/// All rects are in image pixels with a top-left origin (like annotations).
struct RecognizedText {
    struct Word {
        let string: String
        /// The word's horizontal extent over the full height of its line.
        let rect: CGRect
        let line: Int
    }

    struct Line {
        let rect: CGRect
        /// Lines side by side (e.g. table cells) share a row.
        let row: Int
        let words: Range<Int>
    }

    let words: [Word]
    let lines: [Line]

    var isEmpty: Bool { words.isEmpty }

    static let empty = RecognizedText(words: [], lines: [])

    /// `items` are recognised lines with their words, in any order.
    static func build(_ items: [(rect: CGRect, words: [(String, CGRect)])]) -> RecognizedText {
        // Top to bottom; lines whose centres are level form one row, read left to right.
        let sorted = items.filter { !$0.words.isEmpty }.sorted { $0.rect.midY < $1.rect.midY }
        var rows: [[(rect: CGRect, words: [(String, CGRect)])]] = []
        var rowMid: CGFloat = 0, rowHeight: CGFloat = 0
        for item in sorted {
            if !rows.isEmpty, abs(item.rect.midY - rowMid) < min(item.rect.height, rowHeight) * 0.5 {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
                rowMid = item.rect.midY
                rowHeight = item.rect.height
            }
        }

        var words: [Word] = [], lines: [Line] = []
        for (r, row) in rows.enumerated() {
            for item in row.sorted(by: { $0.rect.minX < $1.rect.minX }) {
                let start = words.count
                for (string, rect) in item.words {
                    words.append(Word(string: string, rect: rect, line: lines.count))
                }
                lines.append(Line(rect: item.rect, row: r, words: start..<words.count))
            }
        }
        return RecognizedText(words: words, lines: lines)
    }

    // MARK: Selection helpers

    /// The selected words as text: spaces within a line, a tab between far-apart
    /// lines on the same row (pastes into spreadsheet cells), newlines between rows.
    func text(for selection: Set<Int>) -> String {
        var out = ""
        var previous: Word?
        for i in selection.sorted() where words.indices.contains(i) {
            let w = words[i]
            if let p = previous {
                if p.line == w.line {
                    out += " "
                } else if lines[p.line].row == lines[w.line].row {
                    out += w.rect.minX - p.rect.maxX > lines[w.line].rect.height * 1.5 ? "\t" : " "
                } else {
                    out += "\n"
                }
            }
            out += w.string
            previous = w
        }
        return out
    }

    /// The word closest to `p`: same line first, then horizontally nearest.
    func nearestWord(to p: CGPoint) -> Int? {
        func distance(_ i: Int) -> (CGFloat, CGFloat) {
            let line = lines[words[i].line].rect, r = words[i].rect
            let dy = p.y < line.minY ? line.minY - p.y : max(0, p.y - line.maxY)
            let dx = p.x < r.minX ? r.minX - p.x : max(0, p.x - r.maxX)
            return (dy, dx)
        }
        return words.indices.min { distance($0) < distance($1) }
    }

    /// The word under `p` (within `tolerance` pixels), if any.
    func word(at p: CGPoint, tolerance: CGFloat) -> Int? {
        words.indices.first { words[$0].rect.insetBy(dx: -tolerance, dy: -tolerance).contains(p) }
    }

    func words(intersecting rect: CGRect) -> Set<Int> {
        Set(words.indices.filter { words[$0].rect.intersects(rect) })
    }
}

/// On-device text recognition (Vision). Nothing leaves the Mac.
enum TextRecognizer {
    /// Accurate passes run one at a time: loading that model is heavy.
    private static let accurateQueue = DispatchQueue(label: "dev.rapshot.text-recognition", qos: .userInitiated)

    /// Calls `update` on the main queue twice: first with a quick pass (well under a
    /// second), then with the accurate pass (`final == true`). The accurate model can
    /// take a long time to load the first time, or fail when macOS is busy; then the
    /// quick result is delivered again as the final one.
    static func recognize(_ image: CGImage, update: @escaping (_ text: RecognizedText, _ final: Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let quick = recognizeNow(image, level: .fast)
            DispatchQueue.main.async { update(quick ?? .empty, false) }
            accurateQueue.async {
                let best = recognizeNow(image, level: .accurate)
                DispatchQueue.main.async { update(best ?? quick ?? .empty, true) }
            }
        }
    }

    /// nil if recognition failed.
    static func recognizeNow(_ image: CGImage, level: VNRequestTextRecognitionLevel) -> RecognizedText? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            NSLog("RapShot: text recognition (\(level == .fast ? "fast" : "accurate")) failed: \(error)")
            return nil
        }

        let width = CGFloat(image.width), height = CGFloat(image.height)
        // Vision rects are normalised with a bottom-left origin.
        func pixels(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * width, y: (1 - r.maxY) * height, width: r.width * width, height: r.height * height)
        }

        var items: [(rect: CGRect, words: [(String, CGRect)])] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let string = candidate.string
            let lineRect = pixels(observation.boundingBox)
            var words: [(String, CGRect)] = []
            // Split on whitespace only, so "doc's", "issue." and "1,250.00" stay whole.
            var i = string.startIndex
            while let start = string[i...].firstIndex(where: { !$0.isWhitespace }) {
                let end = string[start...].firstIndex(where: \.isWhitespace) ?? string.endIndex
                let box = (try? candidate.boundingBox(for: start..<end)).flatMap { $0 }.map { pixels($0.boundingBox) }
                    ?? lineRect
                let x0 = max(lineRect.minX, box.minX), x1 = min(lineRect.maxX, box.maxX)
                words.append((String(string[start..<end]),
                              CGRect(x: x0, y: lineRect.minY, width: max(1, x1 - x0), height: lineRect.height)))
                i = end
            }
            items.append((lineRect, words))
        }
        return .build(items)
    }
}
