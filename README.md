# RapShot

<img src="docs/icon.png" width="128" align="right" alt="RapShot icon">

A tiny menu-bar screenshot annotator for macOS.

**⌘⇧4 → select an area → draw arrows/boxes → Esc → it's on your clipboard.**
No file is left on the Desktop, and you can still save a PNG when you want one.

## Download

**[⬇ RapShot-1.0.dmg](https://github.com/jakartanotebook/rapshot/raw/main/dist/RapShot-1.0.dmg)**
(in this repo at [`dist/RapShot-1.0.dmg`](dist/RapShot-1.0.dmg))

Requires macOS 14 Sonoma or later on an Apple Silicon Mac (M1 or newer).

## Install

1. Open **RapShot-1.0.dmg** and drag **RapShot** onto the **Applications** folder.
2. Open RapShot from Applications. A RAP icon appears in the menu bar (there is no Dock icon).
3. **"Apple could not verify RapShot…"**: RapShot isn't notarized by Apple yet, so the first launch is
   blocked. Click **Done**, go to **System Settings › Privacy & Security**, scroll down and click
   **Open Anyway** next to RapShot, then confirm. You only do this once.
4. **Screen Recording**: macOS asks for permission the first time. Turn **RapShot** on in
   **System Settings › Privacy & Security › Screen & System Audio Recording**, then choose
   **Restart RapShot** from the menu-bar icon. Without this, captures show only your wallpaper.
5. Optional: menu-bar icon → **Launch at Login**.

Press **⌘⇧4** and you're capturing.

**Updating:** quit RapShot, drag the new version onto Applications and replace the old one.

**Uninstalling:** menu-bar icon → **Quit RapShot** (this gives ⌘⇧4 back to macOS), then delete
RapShot from Applications.

### Troubleshooting

- **It keeps asking for Screen Recording although it's switched on.** The entry belongs to an older
  copy. In Screen & System Audio Recording select RapShot, remove it with **−**, open RapShot again,
  allow it, then **Restart RapShot**. Or in Terminal: `tccutil reset ScreenCapture dev.rapshot.RapShot`.
- **⌘⇧4 does the normal macOS screenshot.** Check menu-bar icon → **Use ⌘⇧4 for RapShot** is ticked.
- **⌘⇧4 does nothing after RapShot crashed or was force-quit.** Open RapShot again (or untick
  **Use ⌘⇧4 for RapShot**, which hands the shortcut back to macOS).

## Use

| Key | Action |
| --- | --- |
| ⌘⇧4 | Capture area (Space while selecting = capture a window, Esc = cancel) |
| A / R / T / H / B / N | Arrow (default) / Box / Text / Highlighter / Pixelate / Numbered step |
| Shift while dragging | Snap arrow to 45°, make box square |
| Click an annotation | Select it: drag to move, drag handles to reshape, arrow keys to nudge, Delete to remove |
| Double-click text | Edit it (Enter = done, Shift+Enter = new line) |
| ⌘Z / ⇧⌘Z | Undo / Redo |
| **Esc** | **Copy to clipboard and close** |
| ⌘C | Copy, keep editing |
| ⌘S | Save as PNG |
| ⌘W / close button | Discard (clipboard untouched) |

While RapShot runs it switches off the macOS "Save picture of selected area" shortcut (⌘⇧4)
so it can use the key itself, and switches it back on when you quit. ⌘⇧3, ⌘⇧5 and ⌃⌘⇧4 are
untouched.

## Build from source

Needs Xcode 16+ (Swift 5.10+).

```bash
scripts/make-signing-cert.sh   # once: local signing certificate (keeps Screen Recording across rebuilds)
scripts/build-app.sh           # build, install to /Applications, launch
```

`scripts/build-app.sh --no-run` installs without launching; `--bundle` only produces
`build/RapShot.app`.

Open any image in the editor: `/Applications/RapShot.app/Contents/MacOS/RapShot --edit image.png`

### Project layout

```
Sources/RapShot/
  AppDelegate.swift, MenuBarController.swift   app shell + menu-bar menu
  Hotkey/        ⌘⇧4 registration + macOS shortcut swap
  Capture/       screencapture -i into memory, Screen Recording permission
  Editor/        editor window, canvas, annotations, toolbar
  Export/        flatten to PNG, clipboard, save
tools/make-art.swift   draws the app icon and DMG background
scripts/               build, DMG and signing scripts
dist/                  released DMGs
```

## Release a DMG

1. Bump `CFBundleShortVersionString` (and `CFBundleVersion`) in `Resources/Info.plist`.
2. Build:
   ```bash
   scripts/make-dmg.sh
   ```
   This creates `dist/RapShot-<version>.dmg`, a drag-to-Applications installer.
3. Commit the new DMG and update the download link at the top of this README.

Sign with the same "RapShot Local Signing" certificate every time, so users' Screen Recording
permission carries over to the update. Keep that certificate in your keychain.

To remove the "Apple could not verify" step, join the Apple Developer Program and build with:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=rapshot scripts/make-dmg.sh
```

The icon and DMG artwork are drawn by `tools/make-art.swift`. `Resources/AppIcon.icns` is
regenerated automatically when that file changes.
