#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIGURATION="${1:-debug}"
swift build -c "$CONFIGURATION"

BINARY=".build/$CONFIGURATION/MemoToKakao"
APP="build/MemoToKakao.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/MemoToKakao"
cp Support/Info.plist "$APP/Contents/Info.plist"
chmod +x "$APP/Contents/MacOS/MemoToKakao"

plutil -lint "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null
codesign --verify --strict "$APP"

echo "APP_READY $APP"
