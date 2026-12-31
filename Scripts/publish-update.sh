#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -swift-version 5 -module-cache-path .build/cache Sources/UpdateManifest.swift Scripts/UpdateKey.swift -o .build/update-key
.build/update-key check
if [[ "${1:-}" == --check ]]; then exit 0; fi

version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
tag="v$version"
Scripts/release-notes.sh "$tag" >/dev/null
clean_main() {
    [[ "$(git branch --show-current)" == main && -z "$(git status --porcelain)" ]] &&
        git merge-base --is-ancestor "$tag" HEAD &&
        git diff --quiet "$tag" HEAD -- Resources Sources Scripts/build.sh Scripts/package.sh Scripts/Icon.swift
}
clean_main || { echo "배포 태그와 일치하는 깨끗한 main에서 실행하세요." >&2; exit 1; }
work=$(mktemp -d "$PWD/.build/publish.XXXXXXXX")
mount="$work/disk"
cleanup() {
    if mount | grep -Fq " on $mount ("; then hdiutil detach "$mount" || return; fi
    rm -rf "$work"
}
trap cleanup EXIT
url="https://github.com/jieumprj/FileJieum/releases/download/$tag"
dmg="FileJieum-$version-universal.dmg"
fetch() {
    curl --proto '=https' --proto-redir '=https' --connect-timeout 10 --max-time 90 -fsSL "$url/$1" -o "$work/$1"
}
echo "GitHub에 게시된 $tag 설치 파일을 기다립니다."
for ((attempt=1; attempt<=60; attempt++)); do
    if fetch SHA256.txt 2>"$work/http.log"; then break; fi
    if [[ $attempt == 60 ]]; then cat "$work/http.log" >&2; exit 1; fi
    sleep 10
done
fetch "$dmg"
(cd "$work" && shasum -a 256 "$dmg" | cmp - SHA256.txt)
hdiutil verify "$work/$dmg" >/dev/null
mkdir "$mount"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mount" "$work/$dmg" >/dev/null
app="$mount/FileJieum.app"
cmp Resources/Info.plist "$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
for arch in arm64 x86_64; do
    lipo "$app/Contents/MacOS/FileJieum" -verify_arch "$arch"
done
hdiutil detach "$mount" >/dev/null

clean_main || exit 1
.build/update-key "$work/$dmg" "$work/latest.json"
mkdir -p Updates
cp "$work/latest.json" Updates/latest.json
git add Updates/latest.json
if ! git diff --cached --quiet -- Updates/latest.json; then
    git commit -m "FileJieum $version 업데이트 서명 게시" -- Updates/latest.json
fi
git push origin main
