import AppKit

protocol EditorToolbarDelegate: AnyObject {
    func toolbarSelectedTool(_ tool: Tool)
    func toolbarSelectedColor(_ color: NSColor)
    func toolbarSelectedSize(_ size: StrokeSize)
    func toolbarUndo()
    func toolbarRedo()
    func toolbarCopy()
    func toolbarSave()
}

final class EditorToolbar: NSView {
    weak var delegate: EditorToolbarDelegate?

    private let tools = NSSegmentedControl()
    private let sizes = NSSegmentedControl()
    private var swatches: [ColorSwatch] = []

    init() {
        super.init(frame: .zero)

        tools.segmentCount = Tool.allCases.count
        tools.trackingMode = .selectOne
        tools.segmentStyle = .texturedRounded
        for (i, t) in Tool.allCases.enumerated() {
            tools.setImage(NSImage(systemSymbolName: t.symbol, accessibilityDescription: t.title), forSegment: i)
            tools.setToolTip(t.title, forSegment: i)
            tools.setWidth(34, forSegment: i)
        }
        tools.selectedSegment = 0
        tools.target = self
        tools.action = #selector(toolChanged)

        for (i, c) in Palette.colors.enumerated() {
            let s = ColorSwatch(color: c)
            s.isSelected = i == 0
            s.target = self
            s.action = #selector(colorClicked(_:))
            swatches.append(s)
        }

        sizes.segmentCount = StrokeSize.allCases.count
        sizes.trackingMode = .selectOne
        sizes.segmentStyle = .texturedRounded
        for s in StrokeSize.allCases {
            sizes.setLabel(s.label, forSegment: s.rawValue)
            sizes.setWidth(26, forSegment: s.rawValue)
        }
        sizes.setToolTip("Line / text size", forSegment: 0)
        sizes.selectedSegment = StrokeSize.medium.rawValue
        sizes.target = self
        sizes.action = #selector(sizeChanged)

        let undo = iconButton("arrow.uturn.backward", tip: "Undo (⌘Z)", action: #selector(undoClicked))
        let redo = iconButton("arrow.uturn.forward", tip: "Redo (⇧⌘Z)", action: #selector(redoClicked))
        let copy = textButton("Copy", symbol: "doc.on.doc", tip: "Copy to clipboard (⌘C) — Esc copies and closes",
                              action: #selector(copyClicked))
        let save = textButton("Save…", symbol: "square.and.arrow.down", tip: "Save as PNG (⌘S)",
                              action: #selector(saveClicked))

        let swatchStack = NSStackView(views: swatches)
        swatchStack.spacing = 4

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        let stack = NSStackView(views: [tools, separator(), swatchStack, separator(), sizes, spacer, undo, redo, separator(), copy, save])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        // Keep keyboard focus on the canvas.
        for v in [tools, sizes, undo, redo, copy, save] as [NSControl] { v.refusesFirstResponder = true }
    }

    required init?(coder: NSCoder) { fatalError() }

    func select(tool: Tool) {
        tools.selectedSegment = Tool.allCases.firstIndex(of: tool) ?? 0
    }

    func select(color: NSColor, size: StrokeSize) {
        for s in swatches { s.isSelected = s.color == color }
        sizes.selectedSegment = size.rawValue
    }

    // MARK: Actions

    @objc private func toolChanged() {
        delegate?.toolbarSelectedTool(Tool.allCases[tools.selectedSegment])
    }

    @objc private func colorClicked(_ sender: ColorSwatch) {
        for s in swatches { s.isSelected = s === sender }
        delegate?.toolbarSelectedColor(sender.color)
    }

    @objc private func sizeChanged() {
        delegate?.toolbarSelectedSize(StrokeSize(rawValue: sizes.selectedSegment) ?? .medium)
    }

    @objc private func undoClicked() { delegate?.toolbarUndo() }
    @objc private func redoClicked() { delegate?.toolbarRedo() }
    @objc private func copyClicked() { delegate?.toolbarCopy() }
    @objc private func saveClicked() { delegate?.toolbarSave() }

    // MARK: Helpers

    private func iconButton(_ symbol: String, tip: String, action: Selector) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: self, action: action)
        b.bezelStyle = .texturedRounded
        b.toolTip = tip
        return b
    }

    private func textButton(_ title: String, symbol: String, tip: String, action: Selector) -> NSButton {
        let b = NSButton(title: title, image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!,
                         target: self, action: action)
        b.imagePosition = .imageLeading
        b.bezelStyle = .texturedRounded
        b.toolTip = tip
        return b
    }

    private func separator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 1).isActive = true
        box.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return box
    }
}

final class ColorSwatch: NSControl {
    let color: NSColor
    var isSelected = false { didSet { needsDisplay = true } }

    init(color: NSColor) {
        self.color = color
        super.init(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 20).isActive = true
        heightAnchor.constraint(equalToConstant: 20).isActive = true
        refusesFirstResponder = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 3, dy: 3)
        color.setFill()
        NSBezierPath(ovalIn: r).fill()
        NSColor.black.withAlphaComponent(0.25).setStroke()
        let edge = NSBezierPath(ovalIn: r)
        edge.lineWidth = 0.5
        edge.stroke()
        if isSelected {
            NSColor.controlAccentColor.setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            ring.lineWidth = 2
            ring.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        sendAction(action, to: target)
    }
}
