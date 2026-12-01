import AppKit
import ServiceManagement

final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private unowned let app: AppDelegate

    private let captureItem = NSMenuItem(title: "Capture Area", action: #selector(capture), keyEquivalent: "")
    private let takeOverItem = NSMenuItem(title: "Use ⌘⇧4 for RapShot", action: #selector(toggleTakeOver), keyEquivalent: "")
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")

    init(app: AppDelegate) {
        self.app = app
        super.init()

        statusItem.button?.image = Self.menuBarIcon()

        let menu = NSMenu()
        menu.delegate = self
        for item in [captureItem, takeOverItem, loginItem] { item.target = self }
        captureItem.keyEquivalent = "4"
        captureItem.keyEquivalentModifierMask = [.command, .shift]
        statusLine.isEnabled = false

        menu.addItem(captureItem)
        menu.addItem(.separator())
        menu.addItem(takeOverItem)
        menu.addItem(statusLine)
        menu.addItem(loginItem)
        let perm = NSMenuItem(title: "Screen Recording Permission…", action: #selector(openPermissions), keyEquivalent: "")
        perm.target = self
        menu.addItem(perm)
        let restart = NSMenuItem(title: "Restart RapShot", action: #selector(restartApp), keyEquivalent: "")
        restart.target = self
        menu.addItem(restart)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit RapShot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        statusItem.menu = menu
    }

    /// Viewfinder brackets with an arrow pointing in: the app icon, as a template image.
    private static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let brackets = NSBezierPath()
            let a: CGFloat = 2, b: CGFloat = 16, arm: CGFloat = 4.5
            for (corner, dx, dy) in [(CGPoint(x: a, y: a), 1.0, 1.0), (CGPoint(x: b, y: a), -1.0, 1.0),
                                     (CGPoint(x: a, y: b), 1.0, -1.0), (CGPoint(x: b, y: b), -1.0, -1.0)] {
                brackets.move(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
                brackets.line(to: corner)
                brackets.line(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
            }
            brackets.lineWidth = 1.6
            brackets.lineCapStyle = .round
            brackets.lineJoinStyle = .round
            NSColor.black.setStroke()
            brackets.stroke()

            if let arrow = AnnotationRenderer.arrowPath(from: CGPoint(x: 13, y: 5), to: CGPoint(x: 7, y: 11), width: 2.4) {
                NSColor.black.setFill()
                NSBezierPath(cgPath: arrow).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "RapShot"
        return image
    }

    func refresh() {
        takeOverItem.state = app.takeOverEnabled ? .on : .off
        if app.takeOverEnabled {
            statusLine.title = app.hotKeyActive
                ? "   ⌘⇧4 opens the RapShot editor"
                : "   ⚠︎ Couldn't register ⌘⇧4"
        } else {
            statusLine.title = "   ⌘⇧4 is the normal macOS screenshot"
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    func menuWillOpen(_ menu: NSMenu) { refresh() }

    @objc private func capture() {
        // Let the menu close before the crosshair appears.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [app] in app.startCapture() }
    }

    @objc private func toggleTakeOver() { app.setTakeOver(!app.takeOverEnabled) }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Couldn't change Launch at Login"
            NSApp.activate()
            alert.runModal()
        }
        refresh()
    }

    @objc private func openPermissions() { Permissions.openSettings() }

    @objc private func restartApp() { Permissions.relaunch() }
}
