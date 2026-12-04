#!/usr/bin/env bash
# Builds RapShot.app (Apple Silicon).
#   scripts/build-app.sh              build, install to /Applications, launch
#   scripts/build-app.sh --no-run     build + install, don't launch
#   scripts/build-app.sh --bundle     build build/RapShot.app only (used by make-dmg.sh)
#
# Signing: uses $SIGN_IDENTITY if set (e.g. "Developer ID Application: Your Name (TEAMID)"),
# else "RapShot Local Signing" if present (scripts/make-signing-cert.sh), else ad-hoc.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="RapShot"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"
INSTALL_DIR="/Applications"
MODE="${1:-}"

cd "$ROOT"

# --- App icon (regenerated when the artwork script changes) --------------------
ICNS="$ROOT/Resources/AppIcon.icns"
if [[ ! -f "$ICNS" || "$ROOT/tools/make-art.swift" -nt "$ICNS" ]]; then
  echo "Rendering artwork…"
  swift "$ROOT/tools/make-art.swift" "$BUILD_DIR/art" >/dev/null
  ICONSET="$BUILD_DIR/art/AppIcon.iconset"
  rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  for size in 16 32 128 256 512; do
    sips -z $size $size "$BUILD_DIR/art/icon_1024.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z $double $double "$BUILD_DIR/art/icon_1024.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$ICNS"
fi

# --- Compile (Apple Silicon) ---------------------------------------------------
ARCHS=(--arch arm64)
swift build -c release "${ARCHS[@]}"
BIN="$(swift build -c release "${ARCHS[@]}" --show-bin-path)/$APP_NAME"

# --- Assemble bundle -----------------------------------------------------------
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"

# --- Sign ----------------------------------------------------------------------
IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]] && security find-identity -p codesigning 2>/dev/null | grep -q '"RapShot Local Signing"'; then
  IDENTITY="RapShot Local Signing"
fi
if [[ -n "$IDENTITY" ]]; then
  # Hardened runtime + timestamp are required for notarization with a Developer ID.
  if [[ "$IDENTITY" == Developer\ ID* ]]; then
    codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
  else
    codesign --force --sign "$IDENTITY" "$APP"
  fi
  echo "Signed with \"$IDENTITY\""
else
  codesign --force --sign - "$APP"
  echo "Signed ad-hoc (Screen Recording permission may need re-granting after each rebuild)"
fi
codesign --verify --strict "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/$APP_NAME"))"

# Keep the build copy out of Finder's "Open With" list (only /Applications should be there).
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
unregister_build_copies() {
  "$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
  "$LSREGISTER" -u "$BUILD_DIR/dmg-stage/$APP_NAME.app" >/dev/null 2>&1 || true
}
trap unregister_build_copies EXIT

[[ "$MODE" == "--bundle" ]] && exit 0

# --- Install -------------------------------------------------------------------
# Quit a running copy (it restores the macOS ⌘⇧4 shortcut on quit).
if pgrep -x "$APP_NAME" >/dev/null; then
  osascript -e "tell application id \"dev.rapshot.RapShot\" to quit" >/dev/null 2>&1 || pkill -x "$APP_NAME" || true
  for _ in {1..20}; do pgrep -x "$APP_NAME" >/dev/null || break; sleep 0.2; done
fi

mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_DIR/$APP_NAME.app"
cp -R "$APP" "$INSTALL_DIR/"
echo "Installed to $INSTALL_DIR/$APP_NAME.app"

if [[ "$MODE" != "--no-run" ]]; then
  open "$INSTALL_DIR/$APP_NAME.app"
fi
