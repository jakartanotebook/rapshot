# RapShot

<img src="docs/icon.png" width="128" align="right" alt="RapShot icon">

A tiny menu-bar screenshot annotator for macOS.

**⌘⇧4 → select an area → draw arrows/boxes → Esc → it's on your clipboard.**
No file is left on the Desktop, and you can still save a PNG when you want one.

## Download

**[⬇ RapShot-1.3.1.dmg](https://github.com/jakartanotebook/rapshot/raw/main/dist/RapShot-1.3.1.dmg)**
(in this repo at [`dist/RapShot-1.3.1.dmg`](dist/RapShot-1.3.1.dmg))

Requires macOS 14 Sonoma or later on an Apple Silicon Mac (M1 or newer).

## Install

1. Open **RapShot-1.3.1.dmg** and drag **RapShot** onto the **Applications** folder.
2. Open RapShot from Applications. A RAP icon appears in the menu bar (there is no Dock icon).
3. **"Apple could not verify RapShot…"**: RapShot isn't notarized by Apple yet, so the first launch is
   blocked. Click **Done**, go to **System Settings › Privacy & Security**, scroll down and click
   **Open Anyway** next to RapShot, then confirm. You only do this once.
4. **Screen Recording**: macOS asks for permission the first time. Turn **RapShot** on in
   **System Settings › Privacy & Security › Screen & System Audio Recording**, then choose
   **Restart RapShot** from the menu-bar icon. Without this, captures show only your wallpaper.
5. Optional: menu-bar icon → **Launch at Login**.

Press **⌘⇧4** and you're capturing.

**Updating:** RapShot checks for new versions about once a day. When one is out it asks you, and
**Update Now** downloads it, installs it over the old copy and reopens RapShot. You can also use
menu-bar icon → **Check for Updates…**, or switch off **Check for Updates Automatically**.
(Version 1.0 had no updater: update from 1.0 once by downloading the DMG above.)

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
| Arrow style buttons | Simple (default, straight line + head) or Tapered. Shown next to the tools while the arrow tool or an arrow is selected; applies to the selected arrow too |
| O | Select text: copy text and numbers from the image (see below) |
| Shift while dragging | Snap arrow to 45°, make box square |
| Click an annotation | Select it: drag to move, drag handles to reshape, arrow keys to nudge, Delete to remove |
| Double-click text | Edit it (Enter = done, Shift+Enter = new line) |
| ⌘Z / ⇧⌘Z | Undo / Redo |
| **Esc** | **Copy to clipboard and close** |
| ⌘C | Copy, keep editing |
| ⌘S | Save as PNG |
| ⌘W / close button | Discard (clipboard untouched) |

### Copy text from a capture

Press **O** (or click the **Select text** tool, the last one in the toolbar) and
RapShot outlines the text it finds. Drag across text to select it, like in a document: it's copied
as soon as you let go. Then press Esc to close with that text on the clipboard.

| In Select Text | |
| --- | --- |
| Drag | Select text in reading order |
| ⌥-drag | Select a block (e.g. one column of a table) |
| Double-click / triple-click | Word / whole line |
| ⌘A or **Copy All Text** | All text in the image |
| ⌘C | Copy the selected text again |
| Esc | Close, keeping the selected text on the clipboard |

Text recognition runs on your Mac (Apple's Vision framework); nothing is uploaded.

### Edit images from Finder

Right-click an image in Finder › **Open With › RapShot** (or drop images on the RapShot icon).
It opens in the same editor: draw, then Esc copies the result to the clipboard.

The original file is never changed. ⌘S suggests a new file next to it (`name (RapShot).png`).
Tip: to make it one click, select an image, press ⌘I, set **Open with: RapShot**, and click
**Change All…** only if you want RapShot as the default for that image type.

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
  Editor/        editor window, canvas, annotations, toolbar, text recognition
  Export/        flatten to PNG, clipboard, save
  Update/        update check (dist/latest.json), download, verify, install
tools/make-art.swift   draws the app icon and DMG background
scripts/               build, DMG and signing scripts
notes/<version>.txt    release notes shown in the update prompt
dist/                  released DMGs + latest.json (the update feed)
```

## Release a new version

1. Bump `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`.
2. Write the release notes in `notes/<version>.txt` (shown in the update prompt).
3. Build:
   ```bash
   scripts/make-dmg.sh
   ```
   This creates `dist/RapShot-<version>.dmg`, rewrites `dist/latest.json` and points the
   download link at the top of this README to the new DMG.
4. Commit and push. Installed copies read
   `https://raw.githubusercontent.com/jakartanotebook/rapshot/main/dist/latest.json`
   and offer the update (GitHub may take up to ~5 minutes to serve the new file).

The updater only installs a DMG whose checksum matches `latest.json` and whose app is signed with
the same certificate as the installed copy. So always sign with the same "RapShot Local Signing"
certificate (keep it in your keychain, back it up): with a different one, updates are refused and
users have to re-allow Screen Recording.

To test an update locally, point a copy at a local feed:
`defaults write dev.rapshot.RapShot UpdateFeedURL file:///path/to/latest.json`
(remove it with `defaults delete dev.rapshot.RapShot UpdateFeedURL`).

To remove the "Apple could not verify" step, join the Apple Developer Program and build with:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=rapshot scripts/make-dmg.sh
```

The icon and DMG artwork are drawn by `tools/make-art.swift`. `Resources/AppIcon.icns` is
regenerated automatically when that file changes.
