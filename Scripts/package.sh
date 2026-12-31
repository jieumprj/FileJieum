#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(mktemp -d "$PWD/.build/installer.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto dist/FileJieum.app "$stage/FileJieum.app"
ln -s /Applications "$stage/Applications"
cp Resources/Guide.txt "$stage/설치 및 사용 안내.txt"
version=$(plutil -extract CFBundleShortVersionString raw "$stage/FileJieum.app/Contents/Info.plist")
dmg="dist/FileJieum-$version-universal.dmg"
hdiutil create -ov -volname "FileJieum" -srcfolder "$stage" -fs HFS+ -format UDZO "$dmg"
hdiutil verify "$dmg"
(cd dist && shasum -a 256 "${dmg##*/}" > SHA256.txt)
