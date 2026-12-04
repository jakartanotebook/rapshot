#!/usr/bin/env bash
# Builds dist/RapShot-<version>.dmg: a drag-to-Applications installer, and
# dist/latest.json, which installed copies of RapShot read to find updates.
# Release notes shown in the update prompt come from notes/<version>.txt (optional).
#
# Optional, for public distribution without Gatekeeper warnings:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"  sign app + dmg with Developer ID
#   NOTARY_PROFILE="rapshot"   notarize + staple (create once with:
#                              xcrun notarytool store-credentials rapshot --apple-id … --team-id …)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="RapShot"
BUILD_DIR="$ROOT/build"
DIST_DIR="$ROOT/dist"
DOWNLOAD_BASE="https://github.com/jakartanotebook/rapshot/raw/main/dist"

"$ROOT/scripts/build-app.sh" --bundle

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
VOLNAME="$APP_NAME $VERSION"
DMG="$DIST_DIR/$APP_NAME-$VERSION.dmg"
STAGE="$BUILD_DIR/dmg-stage"
RW_DMG="$BUILD_DIR/$APP_NAME-rw.dmg"

# Background art (rendered by make-art.swift; @1x + @2x combined into one HiDPI tiff)
if [[ ! -f "$BUILD_DIR/art/dmg-background@2x.png" || "$ROOT/tools/make-art.swift" -nt "$BUILD_DIR/art/dmg-background@2x.png" ]]; then
  swift "$ROOT/tools/make-art.swift" "$BUILD_DIR/art" >/dev/null
fi

rm -rf "$STAGE" "$RW_DMG"
mkdir -p "$STAGE/.background" "$DIST_DIR"
cp -R "$BUILD_DIR/$APP_NAME.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
tiffutil -cathidpicheck "$BUILD_DIR/art/dmg-background.png" "$BUILD_DIR/art/dmg-background@2x.png" \
  -out "$STAGE/.background/background.tiff" >/dev/null
cp "$ROOT/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"

# Make sure no stale copy of the volume is mounted.
if [[ -d "/Volumes/$VOLNAME" ]]; then hdiutil detach "/Volumes/$VOLNAME" -force >/dev/null || true; fi

hdiutil create -quiet -srcfolder "$STAGE" -volname "$VOLNAME" -fs HFS+ -format UDRW -ov "$RW_DMG"
DEVICE="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" | awk '/Apple_HFS/ {print $1}')"
MOUNT="/Volumes/$VOLNAME"

# Custom volume icon
if command -v SetFile >/dev/null; then SetFile -a C "$MOUNT"; fi

# Window layout: 660×400, big icons, app on the left, Applications on the right.
echo "Laying out the DMG window (Finder)…"
if ! osascript <<EOF
tell application "Finder"
  tell disk "$VOLNAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 548}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "$APP_NAME.app" of container window to {170, 190}
    set position of item "Applications" of container window to {490, 190}
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF
then
  echo "⚠︎ Finder layout failed (allow Automation access to Finder for your terminal). The DMG still works, just unstyled."
fi

chmod -Rf go-w "$MOUNT" || true
sync
hdiutil detach "$DEVICE" -quiet || hdiutil detach "$DEVICE" -force -quiet

rm -f "$DMG"
hdiutil convert "$RW_DMG" -quiet -format UDZO -imagekey zlib-level=9 -o "$DMG"
rm -f "$RW_DMG"

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
  echo "Signed DMG with \"$SIGN_IDENTITY\""
fi
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi

hdiutil verify -quiet "$DMG"
echo "Created $DMG ($(du -h "$DMG" | cut -f1))"

# --- Update feed ---------------------------------------------------------------
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$ROOT/Resources/Info.plist")"
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$ROOT/Resources/Info.plist")"
SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
NOTES_FILE="$ROOT/notes/$VERSION.txt"
NOTES="$( [[ -f "$NOTES_FILE" ]] && cat "$NOTES_FILE" || true )"
VERSION="$VERSION" BUILD_NUMBER="$BUILD_NUMBER" MIN_OS="$MIN_OS" SHA="$SHA" NOTES="$NOTES" \
URL="$DOWNLOAD_BASE/$APP_NAME-$VERSION.dmg" /usr/bin/python3 - > "$DIST_DIR/latest.json" <<'PY'
import json, os
print(json.dumps({
    "version": os.environ["VERSION"],
    "build": os.environ["BUILD_NUMBER"],
    "url": os.environ["URL"],
    "sha256": os.environ["SHA"],
    "minimumSystemVersion": os.environ["MIN_OS"],
    "notes": os.environ["NOTES"].strip(),
}, indent=2, ensure_ascii=False))
PY
echo "Wrote $DIST_DIR/latest.json"

# Point the README download link at this version.
sed -i '' -E "s/RapShot-[0-9]+(\.[0-9]+)*\.dmg/$APP_NAME-$VERSION.dmg/g" "$ROOT/README.md"

# Keep the staging copy out of Finder's "Open With" list.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$STAGE/$APP_NAME.app" >/dev/null 2>&1 || true
