#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="${VERSION:-0.1.0}"
TAP_NAME="local/magic-mouse"

if ! command -v brew >/dev/null 2>&1; then
    echo "Error: Homebrew (brew) is not installed." >&2
    exit 1
fi

"$ROOT_DIR/scripts/build-app.sh"

ZIP_PATH="$ROOT_DIR/dist/MagicMouseSilenceClick-${VERSION}-macos.zip"
SHA256="$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')"

BREW_REPO="$(brew --repository)"
TAP_DIR="$BREW_REPO/Library/Taps/local/homebrew-magic-mouse"
mkdir -p "$TAP_DIR/Casks"

cat > "$TAP_DIR/Casks/magic-mouse-silence-click.rb" <<EOF
cask "magic-mouse-silence-click" do
  version "${VERSION}"
  sha256 "${SHA256}"

  url "file://${ZIP_PATH}"
  name "Magic Mouse Silence Click"
  desc "Tap-to-click for Apple Magic Mouse respecting Secondary Click and native gestures"
  homepage "https://github.com/sanghyun1128/magic-mouse-silence-click"

  depends_on macos: ">= :sonoma"

  app "MagicMouseSilenceClick.app"

  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/MagicMouseSilenceClick.app"],
                   sudo: false
  end

  zap trash: [
    "~/Library/Preferences/io.github.sanghyun1128.magic-mouse-silence-click.plist",
  ]
end
EOF

echo "==> Installing via Homebrew Cask (${TAP_NAME}/magic-mouse-silence-click)..."
brew trust "${TAP_NAME}" 2>/dev/null || true
HOMEBREW_NO_AUTO_UPDATE=1 brew reinstall --cask "${TAP_NAME}/magic-mouse-silence-click"

echo "==> Launching MagicMouseSilenceClick.app..."
open -a "/Applications/MagicMouseSilenceClick.app"

echo "==> Installed and launched!"
echo "    최초 1회: 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용 에서 'Magic Mouse Silence Click'을 켜 주세요."
