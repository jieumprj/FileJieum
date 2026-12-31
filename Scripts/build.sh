#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="dist/FileJieum.app"
mkdir -p .build/AppIcon.iconset "$app/Contents/MacOS" "$app/Contents/Resources"
swift -module-cache-path .build/cache Scripts/Icon.swift
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$app/Contents/"
ditto Resources/Terminal "$app/Contents/Resources/Terminal"
mkdir -p "$app/Contents/Resources/Shell"
cp Resources/Shell/{.zshenv,.zprofile,.zshrc} "$app/Contents/Resources/Shell/"
plutil -lint "$app/Contents/Info.plist"
for arch in arm64 x86_64; do
    swiftc -swift-version 5 -O -whole-module-optimization -module-cache-path .build/cache \
        -target "$arch-apple-macos13.0" Sources/*.swift -o ".build/FileJieum-$arch"
done
# Replace the executable by rename so an open copy keeps its existing mapped image.
lipo -create .build/FileJieum-{arm64,x86_64} -output .build/FileJieum-universal
mv -f .build/FileJieum-universal "$app/Contents/MacOS/FileJieum"
lipo -archs "$app/Contents/MacOS/FileJieum"
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime "$app"
codesign --verify --strict --deep --verbose=2 "$app"
