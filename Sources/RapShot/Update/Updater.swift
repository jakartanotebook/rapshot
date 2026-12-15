import AppKit

/// Checks `dist/latest.json` in the GitHub repo and offers to install newer versions.
final class Updater {
    static let autoCheckKey = "Updates.autoCheck"
    private static let lastCheckKey = "Updates.lastCheck"
    private static let skippedKey = "Updates.skippedVersion"
    /// Override for testing: `defaults write dev.rapshot.RapShot UpdateFeedURL file:///…/latest.json`
    private static let feedOverrideKey = "UpdateFeedURL"
    private static let checkInterval: TimeInterval = 24 * 60 * 60

    /// Called when `available` or `isBusy` changes (menu refresh).
    var onChange: (() -> Void)?
    private(set) var available: UpdateManifest?
    private(set) var isBusy = false

    private var timer: Timer?
    private var progressPanel: NSPanel?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var autoCheck: Bool {
        get { UserDefaults.standard.object(forKey: Self.autoCheckKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.autoCheckKey)
            onChange?()
        }
    }

    private var feedURL: URL? {
        if let override = UserDefaults.standard.string(forKey: Self.feedOverrideKey) { return URL(string: override) }
        return (Bundle.main.object(forInfoDictionaryKey: "RSUpdateFeedURL") as? String).flatMap(URL.init(string:))
    }

    /// Background checks: shortly after launch, then about once a day.
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in self?.checkIfDue() }
    }

    private func checkIfDue() {
        guard autoCheck else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) >= Self.checkInterval else { return }
        check(userInitiated: false)
    }

    // MARK: - Check

    func check(userInitiated: Bool, installWithoutAsking: Bool = false) {
        guard !isBusy, let feedURL else { return }
        isBusy = true
        onChange?()
        Task { @MainActor in
            var next: (() -> Void)?
            do {
                let manifest = try await UpdateInstaller.fetchManifest(from: feedURL)
                UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
                if isVersion(manifest.version, newerThan: self.currentVersion) {
                    self.available = manifest
                    let skipped = UserDefaults.standard.string(forKey: Self.skippedKey)
                    if installWithoutAsking {
                        next = { self.install(manifest) }
                    } else if userInitiated || skipped != manifest.version {
                        next = { self.offer(manifest, userInitiated: userInitiated) }
                    }
                } else {
                    self.available = nil
                    if userInitiated { next = { self.showUpToDate() } }
                }
            } catch {
                NSLog("RapShot: update check failed: \(error)")
                if userInitiated { next = { self.showError(error, manifest: nil) } }
            }
            self.isBusy = false
            self.onChange?()
            next?()
        }
    }

    /// Menu item "Install Update…" when an update is already known.
    func offerAvailable() {
        if let available { offer(available, userInitiated: true) } else { check(userInitiated: true) }
    }

    private func offer(_ manifest: UpdateManifest, userInitiated: Bool) {
        let alert = NSAlert()
        alert.messageText = "RapShot \(manifest.version) is available"
        var info = "You have version \(currentVersion)."
        if let notes = manifest.notes, !notes.isEmpty { info += "\n\n\(notes)" }
        alert.informativeText = info
        alert.addButton(withTitle: "Update Now")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Skip This Version")
        Focus.activateApp()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            install(manifest)
        case .alertThirdButtonReturn:
            UserDefaults.standard.set(manifest.version, forKey: Self.skippedKey)
        default:
            break
        }
    }

    // MARK: - Install

    private func install(_ manifest: UpdateManifest) {
        if let minimum = manifest.minimumSystemVersion, isVersion(minimum, newerThan: osVersion) {
            showMessage("RapShot \(manifest.version) needs macOS \(minimum) or later.",
                        info: "This Mac is running macOS \(osVersion).")
            return
        }
        guard !isBusy else { return }
        isBusy = true
        onChange?()
        showProgress("Downloading RapShot \(manifest.version)…")

        Task { @MainActor in
            do {
                let target = try UpdateInstaller.installLocation()
                let staged = try await UpdateInstaller.downloadAndStage(manifest)
                self.updateProgress("Installing…")
                try UpdateInstaller.replaceAndRelaunch(staged: staged, target: target)
                NSApp.terminate(nil) // the helper swaps the app once we've quit, then reopens it
            } catch {
                self.hideProgress()
                self.isBusy = false
                self.onChange?()
                self.showError(error, manifest: manifest)
            }
        }
    }

    private var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    // MARK: - UI helpers

    private func showUpToDate() {
        showMessage("You're up to date", info: "RapShot \(currentVersion) is the newest version.")
    }

    private func showMessage(_ title: String, info: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        Focus.activateApp()
        alert.runModal()
    }

    private func showError(_ error: Error, manifest: UpdateManifest?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = manifest == nil ? "Couldn't check for updates" : "Couldn't install the update"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        if manifest != nil { alert.addButton(withTitle: "Download Manually") }
        Focus.activateApp()
        if alert.runModal() == .alertSecondButtonReturn, let url = manifest?.url {
            NSWorkspace.shared.open(url)
        }
    }

    private func showProgress(_ text: String) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 84),
                            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "RapShot Update"
        panel.isReleasedWhenClosed = false
        panel.level = .floating

        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        let spinner = NSProgressIndicator()
        spinner.style = .bar
        spinner.isIndeterminate = true
        spinner.startAnimation(nil)
        let stack = NSStackView(views: [label, spinner])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 34, left: 20, bottom: 18, right: 20)
        spinner.widthAnchor.constraint(equalToConstant: 280).isActive = true
        panel.contentView = stack
        panel.center()
        Focus.activateApp()
        panel.makeKeyAndOrderFront(nil)
        progressPanel = panel
    }

    private func updateProgress(_ text: String) {
        (progressPanel?.contentView as? NSStackView)?.views.compactMap { $0 as? NSTextField }.first?.stringValue = text
    }

    private func hideProgress() {
        progressPanel?.close()
        progressPanel = nil
    }
}
