#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${FUTTER_VERSION:-0.1.0}"
RUST_TARGET="${RUST_TARGET:-aarch64-apple-darwin}"
DIST="$ROOT/dist"
APP="$DIST/FUtter.app"
CONTENTS="$APP/Contents"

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
cp "$ROOT/macos/Info.plist" "$CONTENTS/Info.plist"
printf 'APPL????' > "$CONTENTS/PkgInfo"

for bundle in "$BIN_DIR"/*.bundle; do
    if [ -d "$bundle" ]; then
        cp -R "$bundle" "$CONTENTS/Resources/"
    fi
done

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

echo "Ad-hoc signing (not Developer ID signed and not notarised)"
codesign --force --deep --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP" || true

mkdir -p "$DIST"
rm -f "$DIST/FUtter-$VERSION-arm64.zip" "$DIST/FUtter-$VERSION-arm64.dmg"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$DIST/FUtter-$VERSION-arm64.zip"
hdiutil create -volname "FUtter" -srcfolder "$APP" -ov -format UDZO "$DIST/FUtter-$VERSION-arm64.dmg" >/dev/null

echo "Built:"
ls -lh "$DIST/FUtter-$VERSION-arm64.zip" "$DIST/FUtter-$VERSION-arm64.dmg"
