import AppKit

protocol CanvasViewDelegate: AnyObject {
    func canvasRequestsCopyAndClose()
    func canvasDidSelectTool(_ tool: Tool)
    func canvasSelectionChanged(_ annotation: Annotation?)
}

final class CanvasView: NSView, NSTextViewDelegate {
    weak var delegate: CanvasViewDelegate?
    let document: CaptureDocument

    private(set) var annotations: [Annotation] = [] { didSet { needsDisplay = true } }
    var tool: Tool = .arrow { didSet { if tool != oldValue { commitText(); selectedID = nil } } }
    var color: NSColor = Palette.colors[0]
    var size: StrokeSize = .medium
    var arrowStyle: ArrowStyle = .simple

    private(set) var selectedID: UUID? {
        didSet {
            needsDisplay = true
            delegate?.canvasSelectionChanged(selected)
        }
    }
    private var selected: Annotation? { annotations.first { $0.id == selectedID } }

    // Drag state
    private enum Drag {
        case creating(UUID, start: CGPoint)
        case moving(UUID, last: CGPoint)
        case handle(UUID, Handle)
    }
    private enum Handle { case arrowStart, arrowEnd, corner(Int) }
    private var drag: Drag?
    private var dragSnapshot: [Annotation]?
    private var dragChanged = false

    // Text editing
    private var textView: NSTextView?
    private var editingTextID: UUID?
    private var editingTextOrigin: CGPoint = .zero
    private var editingTemplate: Annotation?

    init(document: CaptureDocument) {
        self.document = document
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Layout (image pixels <-> view points)

    /// View points per image pixel. Never enlarges beyond the capture's real size.
    var viewScale: CGFloat {
        let px = document.pixelSize
        guard px.width > 0, px.height > 0, bounds.width > 0, bounds.height > 0 else { return 1 / document.scale }
        let pad: CGFloat = 16
        let fit = min((bounds.width - pad * 2) / px.width, (bounds.height - pad * 2) / px.height)
        return max(0.01, min(fit, 1 / document.scale))
    }

    var imageRect: CGRect {
        let s = viewScale
        let w = document.pixelSize.width * s, h = document.pixelSize.height * s
        return CGRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(), width: w, height: h)
    }

    private func toImage(_ p: CGPoint) -> CGPoint {
        let r = imageRect, s = viewScale
        return CGPoint(x: (p.x - r.minX) / s, y: (p.y - r.minY) / s)
    }

    private func toView(_ p: CGPoint) -> CGPoint {
        let r = imageRect, s = viewScale
        return CGPoint(x: r.minX + p.x * s, y: r.minY + p.y * s)
    }

    private func toView(_ rect: CGRect) -> CGRect {
        let o = toView(rect.origin)
        return CGRect(x: o.x, y: o.y, width: rect.width * viewScale, height: rect.height * viewScale)
    }

    private var hitTolerance: CGFloat { 6 / viewScale }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutTextView()
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()

        let r = imageRect
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: NSColor.black.withAlphaComponent(0.25).cgColor)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(r)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.clip(to: r)
        ctx.translateBy(x: r.minX, y: r.minY)
        ctx.scaleBy(x: viewScale, y: viewScale)
        ctx.interpolationQuality = .high
        AnnotationRenderer.render(document: document, annotations: annotations, hiding: editingTextID, in: ctx)
        ctx.restoreGState()

        drawSelection(ctx)
    }

    private func drawSelection(_ ctx: CGContext) {
        guard let a = selected, a.id != editingTextID else { return }
        let outline = toView(a.bounds).insetBy(dx: -4, dy: -4)
        ctx.saveGState()
        ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        if case .arrow = a.kind {} else { ctx.stroke(outline) }
        ctx.restoreGState()

        for p in handlePoints(for: a) {
            let v = toView(p)
            let h = CGRect(x: v.x - 4.5, y: v.y - 4.5, width: 9, height: 9)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: h)
            ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: h)
        }
    }

    private func handlePoints(for a: Annotation) -> [CGPoint] {
        switch a.kind {
        case let .arrow(s, e): return [s, e]
        case .rect, .highlight, .pixelate:
            let r = a.bounds
            return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                    CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        default: return []
        }
    }

    // MARK: - Model mutation + undo

    func setAnnotations(_ new: [Annotation], actionName: String? = nil) {
        let old = annotations
        undoManager?.registerUndo(withTarget: self) { $0.setAnnotations(old, actionName: actionName) }
        if let actionName { undoManager?.setActionName(actionName) }
        annotations = new
        if let id = selectedID, !new.contains(where: { $0.id == id }) { selectedID = nil }
    }

    private func replace(_ a: Annotation) {
        if let i = annotations.firstIndex(where: { $0.id == a.id }) { annotations[i] = a }
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        setAnnotations(annotations.filter { $0.id != id }, actionName: "Delete")
        selectedID = nil
    }

    /// Apply a new colour/size to the selected annotation (from the toolbar).
    func applyStyleToSelection() {
        guard var a = selected else { return }
        a.color = color
        a.size = size
        if case .arrow = a.kind { a.arrowStyle = arrowStyle }
        var copy = annotations
        if let i = copy.firstIndex(where: { $0.id == a.id }) { copy[i] = a }
        setAnnotations(copy, actionName: "Change Style")
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = toImage(convert(event.locationInWindow, from: nil))

        if textView != nil {
            commitText()
            return
        }

        dragSnapshot = annotations
        dragChanged = false

        // 1. Handles of the current selection
        if let a = selected, let h = handle(at: p, for: a) {
            drag = .handle(a.id, h)
            return
        }

        // 2. Existing annotation → select / move / edit text
        if let hit = annotations.last(where: { $0.hitTest(p, tolerance: hitTolerance) }) {
            selectedID = hit.id
            if event.clickCount == 2, case .text = hit.kind {
                beginTextEditing(existing: hit)
                return
            }
            drag = .moving(hit.id, last: p)
            return
        }

        // 3. New annotation with the current tool
        selectedID = nil
        let base = Annotation(kind: .step(center: p), color: color, size: size, scale: document.scale,
                              arrowStyle: arrowStyle)
        switch tool {
        case .step:
            var a = base
            a.kind = .step(center: p)
            setAnnotations(annotations + [a], actionName: "Add Step")
            selectedID = a.id
            dragSnapshot = annotations
            drag = .moving(a.id, last: p)
        case .text:
            var a = base
            a.kind = .text(origin: p, string: "")
            beginTextEditing(new: a)
        case .arrow, .rect, .highlight, .pixelate:
            var a = base
            switch tool {
            case .arrow: a.kind = .arrow(start: p, end: p)
            case .rect: a.kind = .rect(CGRect(origin: p, size: .zero))
            case .highlight: a.kind = .highlight(CGRect(origin: p, size: .zero))
            default: a.kind = .pixelate(CGRect(origin: p, size: .zero))
            }
            annotations.append(a)
            drag = .creating(a.id, start: p)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        var p = toImage(convert(event.locationInWindow, from: nil))
        let shift = event.modifierFlags.contains(.shift)

        switch drag {
        case let .creating(id, start):
            guard var a = annotations.first(where: { $0.id == id }) else { return }
            if case .arrow = a.kind {
                if shift { p = snap45(from: start, to: p) }
                a.kind = .arrow(start: start, end: p)
            } else {
                if shift { p = square(from: start, to: p) }
                a = a.withBox(CGRect(x: min(start.x, p.x), y: min(start.y, p.y),
                                     width: abs(p.x - start.x), height: abs(p.y - start.y)))
            }
            replace(a)
            dragChanged = true

        case let .moving(id, last):
            guard let a = annotations.first(where: { $0.id == id }) else { return }
            replace(a.translated(by: p - last))
            self.drag = .moving(id, last: p)
            dragChanged = true

        case let .handle(id, h):
            guard var a = annotations.first(where: { $0.id == id }) else { return }
            switch (h, a.kind) {
            case let (.arrowStart, .arrow(_, e)):
                a.kind = .arrow(start: shift ? snap45(from: e, to: p) : p, end: e)
            case let (.arrowEnd, .arrow(s, _)):
                a.kind = .arrow(start: s, end: shift ? snap45(from: s, to: p) : p)
            case let (.corner(i), _):
                guard let r = a.boxRect else { return }
                let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                               CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
                let anchor = corners[(i + 2) % 4]
                if shift { p = square(from: anchor, to: p) }
                a = a.withBox(CGRect(x: min(anchor.x, p.x), y: min(anchor.y, p.y),
                                     width: abs(p.x - anchor.x), height: abs(p.y - anchor.y)))
            default: return
            }
            replace(a)
            dragChanged = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = nil; dragSnapshot = nil; dragChanged = false }
        guard let drag else { return }

        if case let .creating(id, _) = drag {
            // Drop accidental clicks.
            guard let a = annotations.first(where: { $0.id == id }) else { return }
            let tooSmall = a.bounds.width * viewScale < 4 && a.bounds.height * viewScale < 4
            if tooSmall {
                annotations.removeAll { $0.id == id }
                return
            }
            registerDragUndo(actionName: "Add")
            selectedID = id
            return
        }
        if dragChanged { registerDragUndo(actionName: "Move") }
    }

    private func registerDragUndo(actionName: String) {
        guard let snapshot = dragSnapshot else { return }
        undoManager?.registerUndo(withTarget: self) { $0.setAnnotations(snapshot, actionName: actionName) }
        undoManager?.setActionName(actionName)
    }

    private func handle(at p: CGPoint, for a: Annotation) -> Handle? {
        let tol = 7 / viewScale
        let points = handlePoints(for: a)
        for (i, hp) in points.enumerated() where hypot(hp.x - p.x, hp.y - p.y) <= tol {
            if case .arrow = a.kind { return i == 0 ? .arrowStart : .arrowEnd }
            return .corner(i)
        }
        return nil
    }

    private func snap45(from s: CGPoint, to p: CGPoint) -> CGPoint {
        let angle = atan2(p.y - s.y, p.x - s.x)
        let snapped = (angle / (.pi / 4)).rounded() * (.pi / 4)
        let len = hypot(p.x - s.x, p.y - s.y)
        return CGPoint(x: s.x + cos(snapped) * len, y: s.y + sin(snapped) * len)
    }

    private func square(from s: CGPoint, to p: CGPoint) -> CGPoint {
        let side = max(abs(p.x - s.x), abs(p.y - s.y))
        return CGPoint(x: s.x + (p.x >= s.x ? side : -side), y: s.y + (p.y >= s.y ? side : -side))
    }

    override func resetCursorRects() {
        addCursorRect(imageRect, cursor: tool == .text ? .iBeam : .crosshair)
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 53: // Esc
            delegate?.canvasRequestsCopyAndClose()
            return
        case 51, 117: // Delete, Forward delete
            deleteSelected()
            return
        case 36, 76: // Return: edit selected text
            if let a = selected, case .text = a.kind { beginTextEditing(existing: a); return }
        case 123, 124, 125, 126: // arrows nudge the selection
            if let a = selected {
                let step: CGFloat = (mods.contains(.shift) ? 10 : 1) * document.scale
                let d: CGVector = [123: CGVector(dx: -step, dy: 0), 124: CGVector(dx: step, dy: 0),
                                   125: CGVector(dx: 0, dy: step), 126: CGVector(dx: 0, dy: -step)][event.keyCode]!
                var copy = annotations
                if let i = copy.firstIndex(where: { $0.id == a.id }) { copy[i] = a.translated(by: d) }
                setAnnotations(copy, actionName: "Nudge")
                return
            }
        default:
            break
        }
        if mods.subtracting([.shift, .capsLock]).isEmpty,
           let ch = event.charactersIgnoringModifiers?.lowercased().first,
           let t = Tool.allCases.first(where: { $0.shortcut == ch }) {
            tool = t
            delegate?.canvasDidSelectTool(t)
            window?.invalidateCursorRects(for: self)
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        delegate?.canvasRequestsCopyAndClose()
    }

    // MARK: - Text editing

    private func beginTextEditing(new a: Annotation) {
        editingTemplate = a
        editingTextID = nil
        if case let .text(origin, _) = a.kind { editingTextOrigin = origin }
        showTextView(string: "", annotation: a)
    }

    private func beginTextEditing(existing a: Annotation) {
        guard case let .text(origin, string) = a.kind else { return }
        editingTemplate = a
        editingTextID = a.id
        editingTextOrigin = origin
        selectedID = a.id
        showTextView(string: string, annotation: a)
        needsDisplay = true
    }

    private func showTextView(string: String, annotation a: Annotation) {
        let tv = NSTextView(frame: .zero)
        tv.delegate = self
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.importsGraphics = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = CGSize(width: 100_000, height: 100_000)
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.font = NSFont.systemFont(ofSize: a.fontSize * viewScale, weight: .bold)
        tv.textColor = a.color
        tv.insertionPointColor = a.color
        tv.string = string
        tv.wantsLayer = true
        tv.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.7).cgColor
        tv.layer?.borderWidth = 1
        addSubview(tv)
        textView = tv
        layoutTextView()
        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
    }

    private func layoutTextView() {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc).size
        let lineHeight = (tv.font.map { lm.defaultLineHeight(for: $0) }) ?? 20
        let origin = toView(editingTextOrigin)
        tv.frame = CGRect(x: origin.x, y: origin.y,
                          width: max(used.width + 4, 20), height: max(used.height, lineHeight))
    }

    func textDidChange(_ notification: Notification) { layoutTextView() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            commitText()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                commitText()
            }
            return true
        default:
            return false
        }
    }

    /// Ends text editing (if any) and writes the result into the model.
    func commitText() {
        guard let tv = textView, let template = editingTemplate else { return }
        let string = tv.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : tv.string
        textView = nil
        tv.delegate = nil
        tv.removeFromSuperview()
        let existingID = editingTextID
        editingTextID = nil
        editingTemplate = nil

        var a = template
        a.kind = .text(origin: editingTextOrigin, string: string)
        if let existingID {
            var copy = annotations
            if string.isEmpty {
                copy.removeAll { $0.id == existingID }
            } else if let i = copy.firstIndex(where: { $0.id == existingID }) {
                copy[i] = a
            }
            setAnnotations(copy, actionName: "Edit Text")
        } else if !string.isEmpty {
            setAnnotations(annotations + [a], actionName: "Add Text")
            selectedID = a.id
        }
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    var isEditingText: Bool { textView != nil }
}
