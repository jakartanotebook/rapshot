import AppKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let takeOverKey = "TakeOverCmdShift4"

    private static var retained: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        retained = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    private var menuBar: MenuBarController!
    private let hotKeys = HotKeyManager()
    private let capture = CaptureService()
    private let updater = Updater()
    private var editors: [EditorWindowController] = []
    private var signalSources: [DispatchSourceSignal] = []

    var takeOverEnabled: Bool { UserDefaults.standard.bool(forKey: Self.takeOverKey) }
    var hotKeyActive: Bool { hotKeys.isRegistered }

    /// True when another RapShot is already running and this one was started
    /// only to open an image (`--edit`). It then leaves ⌘⇧4, the menu-bar icon
    /// and updates to the main copy, and quits when its editor closes.
    private var isSecondary = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [Self.takeOverKey: true])
        let args = CommandLine.arguments

        // Only one RapShot at a time: two copies would both grab ⌘⇧4.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if !others.isEmpty {
            guard args.contains("--edit") else { exit(0) } // skip terminate hooks: the other copy owns ⌘⇧4
            isSecondary = true
        }

        installMainMenu()
        installSignalHandlers()

        if isSecondary {
            if let i = args.firstIndex(of: "--edit"), i + 1 < args.count,
               let doc = CaptureService.loadDocument(at: URL(fileURLWithPath: args[i + 1])) {
                openEditor(doc)
            } else {
                exit(0)
            }
            return
        }

        hotKeys.onPress = { [weak self] in self?.startCapture() }
        capture.onCapture = { [weak self] doc in self?.openEditor(doc) }

        menuBar = MenuBarController(app: self, updater: updater)
        updater.onChange = { [weak self] in self?.menuBar.refresh() }

        if takeOverEnabled {
            enableTakeOver()
        } else {
            // In case a previous run crashed while holding the shortcut.
            SystemShortcutSwap.restoreSystemShortcut()
        }
        menuBar.refresh()

        // `RapShot --edit /path/to/image.png` opens an existing image in the editor.
        if let i = args.firstIndex(of: "--edit"), i + 1 < args.count,
           let doc = CaptureService.loadDocument(at: URL(fileURLWithPath: args[i + 1])) {
            openEditor(doc)
        } else {
            Permissions.requestOnFirstLaunch()
        }

        if args.contains("--update-now") {
            // Testing hook: install an available update without asking.
            updater.check(userInitiated: true, installWithoutAsking: true)
        } else {
            updater.start()
        }
    }

    /// Finder "Open With › RapShot" (and dropping images on the app icon).
    func application(_ application: NSApplication, open urls: [URL]) {
        openImages(urls)
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !isSecondary else { return }
        hotKeys.unregister()
        SystemShortcutSwap.restoreSystemShortcut()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { startCapture() }
        return false
    }

    // MARK: - Actions

    func startCapture() {
        guard Permissions.ensureForCapture() else { return }
        capture.captureArea()
    }

    func setTakeOver(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.takeOverKey)
        if on { enableTakeOver() } else { disableTakeOver() }
        menuBar.refresh()
    }

    private func enableTakeOver() {
        SystemShortcutSwap.disableSystemShortcut()
        hotKeys.register()
    }

    private func disableTakeOver() {
        hotKeys.unregister()
        SystemShortcutSwap.restoreSystemShortcut()
    }

    // MARK: - Editors

    private func openImages(_ urls: [URL]) {
        var opened = 0
        for url in urls.prefix(5) {
            if let doc = CaptureService.loadDocument(at: url) {
                openEditor(doc)
                opened += 1
            }
        }
        if opened == 0, !urls.isEmpty { NSSound.beep() }
    }

    private func openEditor(_ doc: CaptureDocument) {
        let editor = EditorWindowController(document: doc)
        editor.onClose = { [weak self, weak editor] in
            guard let self, let editor else { return }
            self.editors.removeAll { $0 === editor }
            if self.editors.isEmpty {
                if self.isSecondary { NSApp.terminate(nil); return }
                // Hand focus back to the app you were in, ready for ⌘V.
                NSApp.hide(nil)
            }
        }
        editors.append(editor)
        editor.present()
    }

    // MARK: - Setup

    /// Even as a menu-bar app, a main menu makes standard key equivalents
    /// (⌘Z, ⌘C, ⌘V, ⌘A…) work inside text fields.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit RapShot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Save…", action: #selector(EditorWindowController.saveDocument(_:)), keyEquivalent: "s")
        fileMenu.addItem(withTitle: "Close (Discard)", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    /// Make sure `kill`/logout still restore the macOS shortcut.
    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }
}
