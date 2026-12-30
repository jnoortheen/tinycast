#!/bin/bash
# Build and launch the local Debug channel (Tinycast Dev.app).
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
unset CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH OBJC_INCLUDE_PATH

xcodebuild build \
  -project Tinycast.xcodeproj \
  -scheme Tinycast \
  -configuration Debug \
  -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath build/DerivedData \
  -quiet

if pgrep -x "Tinycast Dev" >/dev/null 2>&1; then
    pkill -x "Tinycast Dev" 2>/dev/null || true
    for _ in {1..30}; do
        pgrep -x "Tinycast Dev" >/dev/null 2>&1 || break
        sleep 0.1
    done
fi
open "build/DerivedData/Build/Products/Debug/Tinycast Dev.app"
