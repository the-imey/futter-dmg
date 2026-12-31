#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${FUTTER_VERSION:-0.1.3}"
ARM_TARGET="aarch64-apple-darwin"
X64_TARGET="x86_64-apple-darwin"
DIST="$ROOT/dist"
APP="$DIST/FUtter.app"
CONTENTS="$APP/Contents"
ZIP="$DIST/FUtter-$VERSION-universal.zip"
DMG="$DIST/FUtter-$VERSION-universal.dmg"
CORE_UNIVERSAL_DIR="$ROOT/core/target/universal/release"

echo "Building FUtter core for $ARM_TARGET and $X64_TARGET"
cargo build --release --manifest-path "$ROOT/core/Cargo.toml" --target "$ARM_TARGET"
cargo build --release --manifest-path "$ROOT/core/Cargo.toml" --target "$X64_TARGET"
mkdir -p "$CORE_UNIVERSAL_DIR"
lipo -create \
    "$ROOT/core/target/$ARM_TARGET/release/libfutter_core.a" \
    "$ROOT/core/target/$X64_TARGET/release/libfutter_core.a" \
    -output "$CORE_UNIVERSAL_DIR/libfutter_core.a"
lipo -info "$CORE_UNIVERSAL_DIR/libfutter_core.a"

echo "Building universal SwiftUI app (arm64 + x86_64)"
export LIBRARY_PATH="$CORE_UNIVERSAL_DIR${LIBRARY_PATH:+:$LIBRARY_PATH}"
SWIFT_ARCH_FLAGS=(--arch arm64 --arch x86_64)
BIN_DIR="$(cd "$ROOT/macos" && LIBRARY_PATH="$CORE_UNIVERSAL_DIR" swift build -c release "${SWIFT_ARCH_FLAGS[@]}" --show-bin-path)"
(cd "$ROOT/macos" && LIBRARY_PATH="$CORE_UNIVERSAL_DIR" swift build -c release "${SWIFT_ARCH_FLAGS[@]}" -Xlinker -L"$CORE_UNIVERSAL_DIR")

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
# Copy the licensed font directly too, so startup does not rely on Bundle.module.
cp "$ROOT/assets/fonts/YekanBakhFaNum-VF.ttf" "$CONTENTS/Resources/YekanBakhFaNum-VF.ttf"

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
ARCHS="$(lipo -archs "$CONTENTS/MacOS/FUtter")"
echo "$ARCHS"
if ! echo "$ARCHS" | grep -q "arm64" || ! echo "$ARCHS" | grep -q "x86_64"; then
    echo "The built executable is not universal" >&2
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
SMOKE_LOG="$DIST/smoke.log"
"$CONTENTS/MacOS/FUtter" --no-self-install >"$SMOKE_LOG" 2>&1 &
SMOKE_PID=$!
SMOKE_READY=0
for _ in $(seq 1 80); do
    if grep -Eq "FUtter startup: visibleWindows=[1-9]" "$SMOKE_LOG" 2>/dev/null; then
        SMOKE_READY=1
        break
    fi
    if ! kill -0 "$SMOKE_PID" 2>/dev/null; then
        break
    fi
    sleep 0.25
done
if [ "$SMOKE_READY" -eq 1 ] && kill -0 "$SMOKE_PID" 2>/dev/null; then
    echo "Smoke test: process stayed alive"
    kill "$SMOKE_PID" 2>/dev/null || true
    wait "$SMOKE_PID" 2>/dev/null || true
    cat "$SMOKE_LOG" || true
else
    if kill -0 "$SMOKE_PID" 2>/dev/null; then
        echo "Smoke test: no visible window was reported" >&2
        kill "$SMOKE_PID" 2>/dev/null || true
        wait "$SMOKE_PID" 2>/dev/null || true
    else
        echo "Smoke test: process exited during startup" >&2
        wait "$SMOKE_PID" 2>/dev/null || true
    fi
    cat "$SMOKE_LOG" >&2 || true
    cat "$HOME/Library/Logs/FUtter/futter.log" >&2 || true
    find "$HOME/Library/Logs/DiagnosticReports" -maxdepth 1 -name 'FUtter*' -print -exec tail -100 {} \; 2>/dev/null || true
    exit 1
fi

echo "Smoke testing quarter-size overlay"
SELFTEST_LOG="$DIST/overlay-selftest.log"
set +e
"$CONTENTS/MacOS/FUtter" --no-self-install --overlay-selftest >"$SELFTEST_LOG" 2>&1 &
SELFTEST_PID=$!
SELFTEST_EXITED=0
for _ in $(seq 1 60); do
    if ! kill -0 "$SELFTEST_PID" 2>/dev/null; then
        SELFTEST_EXITED=1
        break
    fi
    sleep 0.25
done
if [ "$SELFTEST_EXITED" -eq 0 ]; then
    kill "$SELFTEST_PID" 2>/dev/null || true
fi
wait "$SELFTEST_PID"
SELFTEST_STATUS=$?
set -e
cat "$SELFTEST_LOG" || true
if [ "$SELFTEST_STATUS" -ne 0 ]; then
    echo "Overlay selftest: process failed (status $SELFTEST_STATUS)" >&2
    sed -n '1,120p' "$HOME/Library/Logs/FUtter/futter.log" 2>/dev/null || true
    exit 1
fi
if ! grep -Eq "FUtter selftest: visible=true width=[0-9.]+ height=30\.0 initial=true expanded=true shrunk=true" "$SELFTEST_LOG"; then
    echo "Overlay selftest: quarter-size geometry or release shrink was not reported" >&2
    exit 1
fi

echo "Testing shortcut validation and migration rules"
"$CONTENTS/MacOS/FUtter" --no-self-install --shortcut-selftest >"$DIST/shortcut-selftest.log" 2>&1
cat "$DIST/shortcut-selftest.log"
grep -q "FUtter shortcut selftest: ok" "$DIST/shortcut-selftest.log"

echo "Testing atomic self-install in a temporary destination"
"$CONTENTS/MacOS/FUtter" --self-install-selftest >"$DIST/install-selftest.log" 2>&1
cat "$DIST/install-selftest.log"
grep -q "FUtter self-install selftest: ok" "$DIST/install-selftest.log"

HELPER_NAME="Install FUtter.command"
HELPER_CONTENT='#!/bin/bash
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LOG="$HOME/Library/Logs/FUtter-install.log"
mkdir -p "$(dirname "$LOG")"
exec > >(tee "$LOG") 2>&1
fail() {
    echo "FUtter install failed: $1"
    osascript -e "display dialog \"FUtter could not be installed: $1\" buttons {\"OK\"} default button 1" >/dev/null 2>&1 || true
    exit 1
}
[ -d "$HERE/FUtter.app" ] || fail "FUtter.app is missing next to this script"
DEST_DIR="/Applications"
if [ ! -w "$DEST_DIR" ]; then
    DEST_DIR="$HOME/Applications"
    mkdir -p "$DEST_DIR" || fail "cannot create $DEST_DIR"
fi
DEST="$DEST_DIR/FUtter.app"
STAGE="$DEST_DIR/.FUtter.installing.$$.app"
BACKUP="$DEST_DIR/.FUtter.backup.$$.app"
pkill -x FUtter 2>/dev/null || true
sleep 1
ditto "$HERE/FUtter.app" "$STAGE" || fail "cannot stage FUtter.app in $DEST_DIR"
codesign --verify --deep --strict "$STAGE" || { rm -rf "$STAGE"; fail "copied app failed signature verification"; }
if [ -e "$DEST" ]; then
    rm -rf "$BACKUP"
    mv "$DEST" "$BACKUP" || { rm -rf "$STAGE"; fail "cannot move the old app aside"; }
fi
if ! mv "$STAGE" "$DEST"; then
    [ -e "$BACKUP" ] && mv "$BACKUP" "$DEST"
    rm -rf "$STAGE"
    fail "cannot install staged FUtter.app"
fi
rm -rf "$BACKUP"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
xattr -cr "$DEST" 2>/dev/null || true
echo "Installed to $DEST"
open "$DEST" || fail "macOS refused to open $DEST"
'
READ_ME='FUtter for macOS (Apple Silicon and Intel)

Option A (recommended): open Install FUtter.command, then confirm in Terminal.
It stages and signature-checks FUtter.app before atomically replacing the copy
in Applications, clears the download quarantine and opens the app.

Option B: drag FUtter.app to Applications yourself. If you launch FUtter from
Downloads or from the mounted DMG, it copies itself to Applications safely and
reopens there automatically. If macOS says the app is damaged or cannot be
verified, run this once in Terminal:

    xattr -dr com.apple.quarantine /Applications/FUtter.app

FUtter is ad-hoc signed, not notarised. After the first launch, grant Microphone,
Input Monitoring and Accessibility in the onboarding Access step. Restart FUtter
once if macOS asks you to after enabling Input Monitoring or Accessibility.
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

echo "Verifying packaged installer permissions"
MOUNT_CHECK="$DIST/mount-check"
rm -rf "$MOUNT_CHECK"
mkdir -p "$MOUNT_CHECK"
hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$MOUNT_CHECK" >/dev/null
ls -l "$MOUNT_CHECK/Install FUtter.command" "$MOUNT_CHECK/FUtter.app/Contents/MacOS/FUtter"
test -x "$MOUNT_CHECK/Install FUtter.command"
test -x "$MOUNT_CHECK/FUtter.app/Contents/MacOS/FUtter"
lipo -archs "$MOUNT_CHECK/FUtter.app/Contents/MacOS/FUtter"
hdiutil detach "$MOUNT_CHECK" >/dev/null
unzip -l "$ZIP" | sed -n '1,20p'

echo "Built:"
ls -lh "$ZIP" "$DMG"
shasum -a 256 "$ZIP" "$DMG"
