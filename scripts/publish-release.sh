#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-0.1.0}"
TAG="v${VERSION#v}"
CLEAN_VERSION="${TAG#v}"

echo "==> Preparing release ${TAG}..."

# Update version in Info.plist & main.swift
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${CLEAN_VERSION}" Resources/Info.plist
sed -i '' "s/static let current = \".*\"/static let current = \"${CLEAN_VERSION}\"/" Sources/MagicMouseSilenceClick/main.swift

git add -A
if ! git diff --cached --quiet; then
    git commit -m "chore: bump version to ${TAG}"
fi

git tag -f "${TAG}"
git push origin main
git push origin "${TAG}" --force

echo "==> Pushed ${TAG} to origin!"
echo "    GitHub Actions가 자동으로 .app 빌드, Release 업로드, Homebrew Cask/Formula SHA256 업데이트를 수행합니다:"
echo "    https://github.com/sanghyun1128/magic-mouse-silence-click/actions"
