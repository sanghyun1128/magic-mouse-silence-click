#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="MagicMouseSilenceClick"
EXECUTABLE_NAME="magic-mouse-silence-click"
BUNDLE_ID="io.github.sanghyun1128.magic-mouse-silence-click"
VERSION="${VERSION:-0.1.2}"
UNIVERSAL="${UNIVERSAL:-0}"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"

export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/clang-module-cache}"

BUILD_ARGS=(-c release --disable-sandbox --cache-path /tmp/spm-cache --manifest-cache local)

BIN_PATH=""
if [[ "$UNIVERSAL" == "1" ]]; then
    echo "==> Building $EXECUTABLE_NAME ($VERSION) as Universal Binary (arm64 + x86_64)..."
    if swift build "${BUILD_ARGS[@]}" --arch arm64 --arch x86_64; then
        BIN_PATH="$(swift build "${BUILD_ARGS[@]}" --arch arm64 --arch x86_64 --show-bin-path)/$EXECUTABLE_NAME"
    else
        echo "Warning: Universal x86_64 slice unsupported by current SDK; falling back to native release build..."
    fi
fi

if [[ -z "$BIN_PATH" || ! -x "$BIN_PATH" ]]; then
    echo "==> Building $EXECUTABLE_NAME ($VERSION) in native release mode..."
    swift build "${BUILD_ARGS[@]}"
    BIN_PATH="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)/$EXECUTABLE_NAME"
fi

if [[ ! -x "$BIN_PATH" ]]; then
    echo "Error: Built executable not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Binary architectures:"
file "$BIN_PATH"

echo "==> Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_BUNDLE/Contents/Info.plist"
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
printf "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

echo "==> Code signing $APP_BUNDLE (ad-hoc, identifier: $BUNDLE_ID)..."
codesign --force --deep --sign - --identifier "$BUNDLE_ID" "$APP_BUNDLE"
codesign --verify --verbose=2 "$APP_BUNDLE"

VERSIONED_ZIP="$DIST_DIR/${APP_NAME}-${VERSION}-macos.zip"
LATEST_ZIP="$DIST_DIR/${APP_NAME}-macos.zip"
rm -f "$VERSIONED_ZIP" "$LATEST_ZIP" "$DIST_DIR/SHA256SUMS.txt"

ditto -c -k --keepParent "$APP_BUNDLE" "$VERSIONED_ZIP"
cp "$VERSIONED_ZIP" "$LATEST_ZIP"

(
    cd "$DIST_DIR"
    shasum -a 256 "${APP_NAME}-${VERSION}-macos.zip" "${APP_NAME}-macos.zip" > SHA256SUMS.txt
)

SHA256="$(shasum -a 256 "$VERSIONED_ZIP" | awk '{print $1}')"
echo "==> Done!"
echo "    App Bundle : $APP_BUNDLE"
echo "    Version Zip: $VERSIONED_ZIP"
echo "    Latest Zip : $LATEST_ZIP"
echo "    SHA256     : $SHA256"
