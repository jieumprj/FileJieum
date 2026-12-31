#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ || ${1:-} != "v$version" ]]; then
    echo "태그와 앱 버전이 일치해야 합니다 (v$version)." >&2
    exit 1
fi
if [[ "$(head -n 1 Resources/Guide.txt)" != "FileJieum $version" ]]; then
    echo "Resources/Guide.txt의 버전을 확인하세요." >&2
    exit 1
fi
awk -v title="## $version" '
    /^## / { active = ($0 == title); if (active) found++; next }
    active {print; if (NF) content++}
    END {if (found != 1 || !content) exit 1}
' CHANGELOG.md || { echo "CHANGELOG.md에서 버전별 변경 내역을 확인하세요." >&2; exit 1; }
