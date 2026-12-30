#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${FUTTER_VERSION:-0.1.0}"
RUST_TARGET="${RUST_TARGET:-aarch64-apple-darwin}"
DIST="$ROOT/dist"
APP="$DIST/FUtter.app"
CONTENTS="$APP/Contents"
ZIP="$DIST/FUtter-$VERSION-arm64.zip"
DMG="$DIST/FUtter-$VERSION-arm64.dmg"

echo "Building FUtter core for $RUST_TARGET"
cargo build --release --manifest-path "$ROOT/core/Cargo.toml" --target "$RUST_TARGET"
CORE_LIB_DIR="$ROOT/core/target/$RUST_TARGET/release"

echo "Building SwiftUI app (arm64)"
export LIBRARY_PATH="$CORE_LIB_DIR${LIBRARY_PATH:+:$LIBRARY_PATH}"
BIN_DIR="$(cd "$ROOT/macos" && LIBRARY_PATH="$CORE_LIB_DIR" swift build -c release --arch arm64 --show-bin-path)"
(cd "$ROOT/macos" && LIBRARY_PATH="$CORE_LIB_DIR" swift build -c release --arch arm64 -Xlinker -L"$CORE_LIB_DIR")

rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

cp "$BIN_DIR/FUtter" "$CONTENTS/MacOS/FUtter"
chmod 755 "$CONTENTS/MacOS/FUtter"
cp "$ROOT/macos/Info.plist" "$CONTENTS/Info.plist"
printf 'APPL????' > "$CONTENTS/PkgInfo"

BUNDLE_COUNT=0
for bundle in "$BIN_DIR"/*.bundle; do
    if [ -d "$bundle" ]; then
        cp -R "$bundle" "$CONTENTS/Resources/"
        BUNDLE_COUNT=$((BUNDLE_COUNT + 1))
    fi
done
if [ "$BUNDLE_COUNT" -eq 0 ]; then
    echo "SwiftPM resource bundle was not produced; Bundle.module would crash on launch." >&2
    find "$BIN_DIR" -maxdepth 2 -print >&2
    exit 1
fi
echo "Bundled resources:"
ls -la "$CONTENTS/Resources"

ICON_SOURCE="$ROOT/assets/AppIcon.png"
if [ -f "$ICON_SOURCE" ]; then
    ICONSET="$DIST/AppIcon.iconset"
    rm -rf "$ICONSET"
    mkdir -p "$ICONSET"
    sips -z 16 16 "$ICON_SOURCE" --out "$ICONSET/icon_16x16.png" >/dev/null
    sips -z 32 32 "$ICON_SOURCE" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
    sips -z 32 32 "$ICON_SOURCE" --out "$ICONSET/icon_32x32.png" >/dev/null
    sips -z 64 64 "$ICON_SOURCE" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
    sips -z 128 128 "$ICON_SOURCE" --out "$ICONSET/icon_128x128.png" >/dev/null
    sips -z 256 256 "$ICON_SOURCE" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
    sips -z 256 256 "$ICON_SOURCE" --out "$ICONSET/icon_256x256.png" >/dev/null
    sips -z 512 512 "$ICON_SOURCE" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
    sips -z 512 512 "$ICON_SOURCE" --out "$ICONSET/icon_512x512.png" >/dev/null
    cp "$ICON_SOURCE" "$ICONSET/icon_512x512@2x.png"
    iconutil -c icns "$ICONSET" -o "$CONTENTS/Resources/AppIcon.icns"
fi

echo "Checking executable architecture"
lipo -archs "$CONTENTS/MacOS/FUtter"
if ! lipo -archs "$CONTENTS/MacOS/FUtter" | grep -q "arm64"; then
    echo "The built executable is not arm64" >&2
    exit 1
fi
otool -L "$CONTENTS/MacOS/FUtter"

echo "Ad-hoc signing (not Developer ID signed and not notarised)"
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"
codesign -dv --verbose=4 "$APP" 2>&1 | sed -n '1,20p'
xattr -cr "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
# Gatekeeper assessment is expected to reject ad-hoc builds; print it for diagnostics only.
spctl --assess --type execute --verbose=4 "$APP" 2>&1 || true

echo "Smoke testing launch"
"$CONTENTS/MacOS/FUtter" >"$DIST/smoke.log" 2>&1 &
SMOKE_PID=$!
sleep 4
if kill -0 "$SMOKE_PID" 2>/dev/null; then
    echo "Smoke test: process stayed alive"
    kill "$SMOKE_PID" 2>/dev/null || true
    wait "$SMOKE_PID" 2>/dev/null || true
else
    echo "Smoke test: process exited during startup" >&2
    cat "$DIST/smoke.log" >&2 || true
    find "$HOME/Library/Logs/DiagnosticReports" -maxdepth 1 -name 'FUtter*' -print -exec tail -100 {} \; 2>/dev/null || true
    exit 1
fi
cat "$DIST/smoke.log" || true

HELPER_NAME="Install FUtter.command"
HELPER_CONTENT='#!/bin/bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DEST_DIR="/Applications"
if [ ! -w "$DEST_DIR" ]; then
    DEST_DIR="$HOME/Applications"
    mkdir -p "$DEST_DIR"
fi
DEST="$DEST_DIR/FUtter.app"
pkill -x FUtter 2>/dev/null || true
rm -rf "$DEST"
cp -R "$HERE/FUtter.app" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
xattr -cr "$DEST" 2>/dev/null || true
open "$DEST"
'
READ_ME='FUtter for macOS (Apple Silicon)

Option A (recommended): open Install FUtter.command, then confirm in Terminal.
It copies FUtter.app to Applications, clears the download quarantine and opens the app.

Option B: drag FUtter.app to Applications. If macOS says the app is damaged or
cannot be verified, run this once in Terminal:

    xattr -dr com.apple.quarantine /Applications/FUtter.app

FUtter is ad-hoc signed, not notarised. After the first launch, grant Microphone,
Input Monitoring, Accessibility and Paste access in the onboarding Access step.
'

rm -rf "$DIST/dmg-root" "$DIST/zip-root"
mkdir -p "$DIST/dmg-root" "$DIST/zip-root"
cp -R "$APP" "$DIST/dmg-root/FUtter.app"
cp -R "$APP" "$DIST/zip-root/FUtter.app"
ln -s /Applications "$DIST/dmg-root/Applications"
printf '%s' "$HELPER_CONTENT" > "$DIST/dmg-root/$HELPER_NAME"
printf '%s' "$HELPER_CONTENT" > "$DIST/zip-root/$HELPER_NAME"
chmod 755 "$DIST/dmg-root/$HELPER_NAME" "$DIST/zip-root/$HELPER_NAME"
printf '%s' "$READ_ME" > "$DIST/dmg-root/Read Me.txt"
printf '%s' "$READ_ME" > "$DIST/zip-root/Read Me.txt"

rm -f "$ZIP" "$DMG"
ditto -c -k --sequesterRsrc "$DIST/zip-root" "$ZIP"
hdiutil create -volname "FUtter" -srcfolder "$DIST/dmg-root" -ov -format UDZO "$DMG" >/dev/null

echo "Built:"
ls -lh "$ZIP" "$DMG"
shasum -a 256 "$ZIP" "$DMG"
