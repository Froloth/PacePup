#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/PacePup.app"
CHARACTERS_SRC="${PACEPUP_CHARACTERS_REPO:-$ROOT_DIR/../pacepup-characters}"

echo "[PacePup] Building release binaries..."
cd "$ROOT_DIR"
BIN_DIR="$(swift build -c release --build-system native --show-bin-path)"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

# Build CLI first and copy under a case-distinct filename so case-insensitive APFS never overwrites `PacePup` GUI binary!
swift build -c release --build-system native --product pacepup
cp "$BIN_DIR/pacepup" "$APP_BUNDLE/Contents/MacOS/pacepup-cli"

swift build -c release --build-system native --product PacePupApp
cp "$BIN_DIR/PacePupApp" "$APP_BUNDLE/Contents/MacOS/PacePup"
chmod +x "$APP_BUNDLE/Contents/MacOS/PacePup" "$APP_BUNDLE/Contents/MacOS/pacepup-cli"

if [ -d "$CHARACTERS_SRC/packs" ]; then
  echo "[PacePup] Bundling character packs from $CHARACTERS_SRC..."
  mkdir -p "$APP_BUNDLE/Contents/Resources/Characters"
  cp -R "$CHARACTERS_SRC/packs" "$APP_BUNDLE/Contents/Resources/Characters/packs"
  if [ -f "$CHARACTERS_SRC/catalog.json" ]; then
    cp "$CHARACTERS_SRC/catalog.json" "$APP_BUNDLE/Contents/Resources/Characters/catalog.json"
  fi
fi

if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ko</string>
    <key>CFBundleDisplayName</key>
    <string>PacePup</string>
    <key>CFBundleExecutable</key>
    <string>PacePup</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.froloth.pacepup</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>PacePup</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

SIGN_ID="${PACEPUP_CODESIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application:/ {print $2; exit}')"
fi

if [ -n "$SIGN_ID" ]; then
  codesign --force --deep --sign "$SIGN_ID" "$APP_BUNDLE"
  echo "[PacePup] Built and signed with certificate identity: $APP_BUNDLE"
else
  codesign --force --deep --sign - "$APP_BUNDLE"
  echo "[PacePup] Built and ad-hoc signed: $APP_BUNDLE"
fi
