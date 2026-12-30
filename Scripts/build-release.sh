#!/bin/bash
# Build a signed Release Tinycast.app locally. Usage: build-release.sh [version]
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
unset CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH OBJC_INCLUDE_PATH
IDENTITY="Tinycast Self-Signed"
DERIVED="build/DerivedData"

if ! security find-identity -p codesigning | grep -q "$IDENTITY"; then
    echo "✗ '$IDENTITY' code-signing identity not found — create it once (docs/signing.md)." >&2
    exit 1
fi

echo "▸ Building signed Tinycast.app (Release)…"
xcodebuild build \
    -project Tinycast.xcodeproj \
    -scheme Tinycast \
    -configuration Release \
    -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$DERIVED" \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY="$IDENTITY" \
    OTHER_CODE_SIGN_FLAGS="--timestamp=none" \
    ${1:+MARKETING_VERSION="$1"} \
    -quiet

APP="$DERIVED/Build/Products/Release/Tinycast.app"
echo "✓ $APP"

if pgrep -x "Tinycast" >/dev/null 2>&1; then
    pkill -x "Tinycast" 2>/dev/null || true
    for _ in {1..30}; do
        pgrep -x "Tinycast" >/dev/null 2>&1 || break
        sleep 0.1
    done
fi
open "$APP"
