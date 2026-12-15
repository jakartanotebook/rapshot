import AppKit
import CoreGraphics

enum Permissions {
    static func requestOnFirstLaunch() {
        // Registers RapShot in System Settings' Screen Recording list (and shows the
        // system prompt the first time). Harmless when already granted.
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
        }
    }

    /// Returns true when it's OK to start a capture.
    static func ensureForCapture() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }

        let alert = NSAlert()
        alert.messageText = "RapShot needs Screen Recording access"
        alert.informativeText = """
        Turn on RapShot in System Settings › Privacy & Security › \
        Screen & System Audio Recording, then click Restart RapShot.

        If RapShot is already on there but you still see this, remove it \
        with the − button, then add it again.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Restart RapShot")
        alert.addButton(withTitle: "Cancel")
        Focus.activateApp()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            CGRequestScreenCaptureAccess()
            openSettings()
        case .alertSecondButtonReturn:
            relaunch()
        default:
            break
        }
        return false
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// macOS only re-reads the permission when the app starts, so restart ourselves.
    static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }
}
