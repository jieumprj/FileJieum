#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -swift-version 5 -module-cache-path .build/cache Sources/Update*.swift Sources/Files.swift Tests/Installer/Smoke.swift -o .build/test-update
.build/test-update "$@"
