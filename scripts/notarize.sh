#!/usr/bin/env bash
set -euo pipefail

: "${DEVELOPER_ID_P12_BASE64:?Missing Developer ID Application certificate}"
: "${P12_PASSWORD:?Missing certificate password}"
: "${APPLE_ID:?Missing Apple account}"
: "${APPLE_TEAM_ID:?Missing Developer Team ID}"
: "${APPLE_APP_PASSWORD:?Missing app-specific password}"
: "${RUNNER_TEMP:?Run on a GitHub-hosted macOS runner}"

app=dist/MagicMouseSilenceClick.app
umask 077
work=$(mktemp -d "$RUNNER_TEMP/mouse-sign.XXXXXXXX")
keychain="$work/signing.keychain-db"
cleanup() {
    security delete-keychain "$keychain" 2>/dev/null || true
    rm -rf "$work"
}
trap cleanup EXIT

password=$(openssl rand -hex 32)
security create-keychain -p "$password" "$keychain"
# codesign resolves identities through the user search list on hosted runners.
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
printf '%s' "$DEVELOPER_ID_P12_BASE64" | base64 -D > "$work/id.p12"
security import "$work/id.p12" -k "$keychain" -P "$P12_PASSWORD" -T /usr/bin/codesign
unset DEVELOPER_ID_P12_BASE64 P12_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
identity=$(security find-identity -v -p codesigning "$keychain" |
    awk -v team="($APPLE_TEAM_ID)" '/"Developer ID Application: / && index($0,team) {print $2}')
[[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || { echo "Expected one matching Developer ID Application identity" >&2; exit 1; }

codesign --force --sign "$identity" --options runtime --timestamp "$app"
codesign --verify --strict --verbose=2 "$app"
ditto -c -k --keepParent "$app" "$work/app.zip"
xcrun notarytool submit "$work/app.zip" --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" \
    --password "$APPLE_APP_PASSWORD" --wait --timeout 30m
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose "$app"
