#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:?Missing version}"
APP_NAME="MagicMouseSilenceClick"
DIST_DIR="$(cd "$(dirname "$0")/../dist" && pwd)"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"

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
