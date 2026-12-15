import AppKit
import UniformTypeIdentifiers

final class EditorWindowController: NSWindowController, NSWindowDelegate, CanvasViewDelegate, EditorToolbarDelegate {
    var onClose: (() -> Void)?

    private let capture: CaptureDocument
    private let canvas: CanvasView
    private let toolbar = EditorToolbar()

    private static let colorKey = "Editor.colorIndex"
    private static let sizeKey = "Editor.size"
    private static let arrowStyleKey = "Editor.arrowStyle"
    private static let saveDirKey = "Editor.lastSaveDirectory"
    private static let toolbarHeight: CGFloat = 44

    private static func title(for doc: CaptureDocument) -> String {
        let name = doc.sourceURL?.lastPathComponent ?? "RapShot"
        return "\(name) — Esc: copy & close   ⌘S: save   ⌘W: discard"
    }

    /// The size last chosen in the S/M/L control (Medium until you pick one).
    private static var pickedSize: StrokeSize {
        StrokeSize(rawValue: UserDefaults.standard.object(forKey: sizeKey) as? Int ?? 1) ?? .medium
    }

    init(document: CaptureDocument) {
        self.capture = document
        self.canvas = CanvasView(document: document)

        let window = NSWindow(contentRect: .zero,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = Self.title(for: document)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.minSize = CGSize(width: 640, height: 260)
        super.init(window: window)
        window.delegate = self

        // Restore last colour/size; the tool always starts as Arrow.
        let defaults = UserDefaults.standard
        let colorIndex = min(max(0, defaults.integer(forKey: Self.colorKey)), Palette.colors.count - 1)
        canvas.color = Palette.colors[colorIndex]
        canvas.size = Self.pickedSize
        canvas.arrowStyle = ArrowStyle(rawValue: defaults.integer(forKey: Self.arrowStyleKey)) ?? .simple
        canvas.tool = .arrow
        canvas.delegate = self
        toolbar.delegate = self
        toolbar.select(tool: .arrow)
        toolbar.select(color: canvas.color, size: canvas.size)
        toolbar.select(arrowStyle: canvas.arrowStyle)
        toolbar.setArrowStyleVisible(true)

        buildLayout(in: window)
        sizeWindow(window)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildLayout(in window: NSWindow) {
        let content = NSView()
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        canvas.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(toolbar)
        content.addSubview(canvas)
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: content.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            toolbar.heightAnchor.constraint(equalToConstant: Self.toolbarHeight),
            canvas.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
    }

    private func sizeWindow(_ window: NSWindow) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let pad: CGFloat = 32
        let maxContent = CGSize(width: visible.width * 0.85,
                                height: visible.height * 0.85 - Self.toolbarHeight - 28)
        let pt = capture.pointSize
        let fit = min(1, (maxContent.width - pad) / pt.width, (maxContent.height - pad) / pt.height)
        // Wide enough for the toolbar in every tool, so it doesn't jump when switching.
        let toolbarWidth = [true, false].map { arrowTool -> CGFloat in
            toolbar.setArrowStyleVisible(arrowTool)
            toolbar.setTextActionsVisible(!arrowTool)
            return toolbar.fittingSize.width
        }.max() ?? 0
        updateToolControls()
        let contentSize = CGSize(width: max(window.minSize.width, toolbarWidth.rounded(.up), (pt.width * fit + pad).rounded()),
                                 height: max(200, (pt.height * fit + pad).rounded()) + Self.toolbarHeight)
        window.setContentSize(contentSize)
        let frame = window.frame
        window.setFrameOrigin(CGPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2))
    }

    func present() {
        guard let window else { return }
        bringToFront(window)

        // When the capture overlay closes, macOS can hand focus back to the app you
        // were in just after the editor took it. Check a few times in the first
        // second and take it back, until you click or type in the editor.
        var used = false
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { event in
            if event.window === window { used = true }
            return event
        }
        let delays: [TimeInterval] = [0.1, 0.25, 0.5, 0.8, 1.2]
        for (attempt, delay) in delays.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak window] in
                if attempt == delays.count - 1, let monitor { NSEvent.removeMonitor(monitor) }
                guard let self, let window, window.isVisible, !used,
                      !(NSApp.isActive && window.isKeyWindow) else { return }
                NSLog("RapShot: editor lost focus to %@, taking it back (try %d)",
                      NSWorkspace.shared.frontmostApplication?.localizedName ?? "?", attempt + 1)
                self.bringToFront(window)
            }
        }
    }

    private func bringToFront(_ window: NSWindow) {
        Focus.activateApp()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        window.makeFirstResponder(canvas)
    }

    // MARK: - Copy / save / close

    private func flattened() -> CGImage? {
        canvas.commitText()
        return Exporter.flatten(document: capture, annotations: canvas.annotations)
    }

    private func copyToClipboard() -> Bool {
        guard let image = flattened() else { NSSound.beep(); return false }
        return Exporter.copyToClipboard(image, pointSize: capture.pointSize)
    }

    func canvasRequestsCopyAndClose() {
        // Selecting text: Esc closes with that text on the clipboard, not the image.
        if let text = canvas.selectedText {
            Exporter.copyText(text)
            window?.close()
            return
        }
        guard copyToClipboard() else { return }
        window?.close()
    }

    /// ⌘C (when not editing text): copy and keep the editor open.
    /// With text selected (Select Text tool) it copies the text instead.
    @objc func copy(_ sender: Any?) {
        if let text = canvas.selectedText {
            Exporter.copyText(text)
            flashTitle(Self.copiedTextMessage(text))
            return
        }
        if copyToClipboard() { flashTitle("Copied to clipboard") }
    }

    private static func copiedTextMessage(_ text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline).count
        if lines <= 1, text.count <= 40 { return "Copied \u{201C}\(text)\u{201D}" }
        return lines <= 1 ? "Copied \(text.count) characters" : "Copied \(lines) lines of text"
    }

    @objc func saveDocument(_ sender: Any?) {
        guard let window, let image = flattened() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        if let source = capture.sourceURL {
            // Opened from Finder: suggest saving next to the original, without overwriting it.
            panel.nameFieldStringValue = source.deletingPathExtension().lastPathComponent + " (RapShot).png"
            panel.directoryURL = source.deletingLastPathComponent()
        } else if let path = UserDefaults.standard.string(forKey: Self.saveDirKey) {
            panel.nameFieldStringValue = Exporter.defaultFileName(for: capture.capturedAt)
            panel.directoryURL = URL(fileURLWithPath: path)
        } else {
            panel.nameFieldStringValue = Exporter.defaultFileName(for: capture.capturedAt)
            panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            UserDefaults.standard.set(url.deletingLastPathComponent().path, forKey: Self.saveDirKey)
            do {
                guard let data = Exporter.pngData(image, pointSize: self.capture.pointSize) else { return }
                try data.write(to: url)
                self.flashTitle("Saved \(url.lastPathComponent)")
            } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }

    @objc func delete(_ sender: Any?) { canvas.deleteSelected() }

    /// Esc when something other than the canvas has focus.
    override func cancelOperation(_ sender: Any?) { canvasRequestsCopyAndClose() }

    private func flashTitle(_ text: String) {
        guard let window else { return }
        let original = Self.title(for: capture)
        window.title = "✓ \(text)"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak window] in window?.title = original }
    }

    func windowWillClose(_ notification: Notification) {
        canvas.commitText()
        onClose?()
    }

    // MARK: - CanvasViewDelegate

    func canvasDidSelectTool(_ tool: Tool) {
        toolbar.select(tool: tool)
        updateToolControls()
    }

    func canvasDidSelectText(_ text: String) {
        Exporter.copyText(text)
        flashTitle(Self.copiedTextMessage(text))
    }

    /// Arrow styles show for the arrow tool, "Copy All Text" for Select Text.
    private func updateToolControls() {
        toolbar.setArrowStyleVisible(canvas.tool == .arrow)
        toolbar.setTextActionsVisible(canvas.tool == .ocr)
    }

    func canvasSelectionChanged(_ annotation: Annotation?) {
        guard let annotation else {
            // Nothing selected: new drawings go back to the size you picked,
            // not the size of whatever was selected last.
            canvas.size = Self.pickedSize
            toolbar.select(color: canvas.color, size: canvas.size)
            updateToolControls()
            return
        }
        // Reflect the selected annotation's style in the toolbar.
        canvas.color = annotation.color
        canvas.size = annotation.size
        toolbar.select(color: annotation.color, size: annotation.size)
        if case .arrow = annotation.kind {
            canvas.arrowStyle = annotation.arrowStyle
            toolbar.select(arrowStyle: annotation.arrowStyle)
            toolbar.setArrowStyleVisible(true)
        } else {
            toolbar.setArrowStyleVisible(canvas.tool == .arrow)
        }
    }

    // MARK: - EditorToolbarDelegate

    func toolbarSelectedTool(_ tool: Tool) {
        canvas.tool = tool
        updateToolControls()
        window?.invalidateCursorRects(for: canvas)
        window?.makeFirstResponder(canvas)
    }

    func toolbarSelectedColor(_ color: NSColor) {
        canvas.color = color
        if let i = Palette.colors.firstIndex(of: color) { UserDefaults.standard.set(i, forKey: Self.colorKey) }
        canvas.applyStyleToSelection()
        window?.makeFirstResponder(canvas)
    }

    func toolbarSelectedSize(_ size: StrokeSize) {
        canvas.size = size
        UserDefaults.standard.set(size.rawValue, forKey: Self.sizeKey)
        canvas.applyStyleToSelection()
        window?.makeFirstResponder(canvas)
    }

    func toolbarSelectedArrowStyle(_ style: ArrowStyle) {
        canvas.arrowStyle = style
        UserDefaults.standard.set(style.rawValue, forKey: Self.arrowStyleKey)
        canvas.applyStyleToSelection()
        if canvas.tool != .arrow {
            canvas.tool = .arrow
            toolbar.select(tool: .arrow)
        }
        window?.makeFirstResponder(canvas)
    }

    func toolbarUndo() { window?.undoManager?.undo() }
    func toolbarRedo() { window?.undoManager?.redo() }
    func toolbarCopy() { copy(nil) }
    func toolbarSave() { saveDocument(nil) }
    func toolbarCopyAllText() {
        canvas.selectAllText()
        window?.makeFirstResponder(canvas)
    }
}
