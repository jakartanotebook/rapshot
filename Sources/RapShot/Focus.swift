import AppKit

enum Focus {
    /// Makes RapShot the active app, so its window gets the keyboard.
    ///
    /// `NSApp.activate()` is cooperative since macOS 14: the system may refuse it
    /// when the app in front hasn't handed over focus, which happens when RapShot
    /// reacts to ⌘⇧4 or a timer rather than a click on its own UI. This call
    /// activates regardless.
    static func activateApp() {
        NSApp.activate(ignoringOtherApps: true)
    }
}
