import Foundation

/// Turns the macOS "Save picture of selected area as a file" shortcut (⌘⇧4) off while
/// RapShot owns it, and puts the original setting back afterwards.
///
/// macOS keeps its screenshot shortcuts in the `com.apple.symbolichotkeys` preferences
/// domain under `AppleSymbolicHotKeys`; entry 30 is ⌘⇧4. After changing it,
/// `activateSettings -u` makes the system pick the change up without logging out.
enum SystemShortcutSwap {
    private static let domain = "com.apple.symbolichotkeys" as CFString
    private static let rootKey = "AppleSymbolicHotKeys" as CFString
    private static let entryID = "30"
    /// '4' (ASCII 52), kVK_ANSI_4 (21), ⌘⇧ (0x120000)
    private static let parameters: [Int] = [52, 21, 1_179_648]

    private static let savedEntryKey = "SystemShortcutSwap.savedEntry"
    private static let disabledByUsKey = "SystemShortcutSwap.disabledByUs"

    /// True while RapShot has the macOS shortcut switched off.
    static var isDisabledByUs: Bool { UserDefaults.standard.bool(forKey: disabledByUsKey) }

    /// Is the macOS ⌘⇧4 shortcut currently active?
    static var systemShortcutEnabled: Bool {
        guard let entry = readAll()[entryID] as? [String: Any] else { return true } // absent = default = on
        return (entry["enabled"] as? Bool) ?? ((entry["enabled"] as? Int).map { $0 != 0 } ?? true)
    }

    static func disableSystemShortcut() {
        var all = readAll()
        let defaults = UserDefaults.standard
        // Only remember the original the first time, so a crash + relaunch can't
        // overwrite it with our own "disabled" entry.
        if !defaults.bool(forKey: disabledByUsKey) {
            if let original = all[entryID],
               let data = try? PropertyListSerialization.data(fromPropertyList: original, format: .binary, options: 0) {
                defaults.set(data, forKey: savedEntryKey)
            } else {
                defaults.removeObject(forKey: savedEntryKey)
            }
            defaults.set(true, forKey: disabledByUsKey)
        }
        all[entryID] = entry(enabled: false)
        writeAll(all)
    }

    static func restoreSystemShortcut() {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: disabledByUsKey) else { return }
        var all = readAll()
        if let data = defaults.data(forKey: savedEntryKey),
           let original = try? PropertyListSerialization.propertyList(from: data, format: nil) {
            all[entryID] = original
        } else {
            // There was no entry before, i.e. macOS defaults (enabled).
            all[entryID] = entry(enabled: true)
        }
        writeAll(all)
        defaults.removeObject(forKey: savedEntryKey)
        defaults.set(false, forKey: disabledByUsKey)
    }

    // MARK: - Private

    private static func entry(enabled: Bool) -> [String: Any] {
        ["enabled": enabled, "value": ["parameters": parameters, "type": "standard"]]
    }

    private static func readAll() -> [String: Any] {
        CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue(rootKey, domain) as? [String: Any]) ?? [:]
    }

    private static func writeAll(_ value: [String: Any]) {
        CFPreferencesSetAppValue(rootKey, value as CFDictionary, domain)
        CFPreferencesAppSynchronize(domain)
        applySettings()
    }

    private static func applySettings() {
        let tool = "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"
        guard FileManager.default.isExecutableFile(atPath: tool) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["-u"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            NSLog("RapShot: activateSettings failed: \(error)")
        }
    }
}
