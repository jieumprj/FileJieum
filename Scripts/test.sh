#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
ffmpeg -loglevel error -f lavfi -i 'color=c=blue:s=320x240:r=24:d=1' -c:v libx264 -y .build/clip.mp4
swiftc -swift-version 5 -module-cache-path .build/cache -D TESTING Sources/*.swift Tests/*.swift -o .build/tests
.build/tests
