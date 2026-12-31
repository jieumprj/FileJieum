#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(git branch --show-current)" != main || -n "$(git status --porcelain)" ]]; then
    echo "main에서 변경 사항을 모두 커밋한 뒤 실행하세요." >&2
    exit 1
fi
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
tag="v$version"
Scripts/release-notes.sh "$tag" >/dev/null
Scripts/publish-update.sh --check
git fetch origin --tags
if git show-ref --verify --quiet "refs/tags/$tag"; then
    echo "$tag 태그가 이미 있습니다. 새 버전을 사용하세요." >&2
    exit 1
fi
if git show-ref --verify --quiet refs/remotes/origin/main; then
    git merge-base --is-ancestor origin/main HEAD || { echo "origin/main 변경 내역을 먼저 반영하세요." >&2; exit 1; }
fi
commit=$(git rev-parse HEAD)
Scripts/test.sh
Scripts/build.sh
Scripts/package.sh
(cd dist && shasum -a 256 -c SHA256.txt)
if [[ "$(git rev-parse HEAD)" != "$commit" || "$(git branch --show-current)" != main || -n "$(git status --porcelain)" ]]; then
    echo "검사 중 소스가 변경되어 배포를 중단했습니다." >&2
    exit 1
fi
git tag -a "$tag" "$commit" -m "FileJieum $version"
git push --atomic --set-upstream origin main "refs/tags/$tag"
echo "$tag 전송 완료. GitHub Actions에서 릴리스 게시 결과를 확인하세요."
Scripts/publish-update.sh
