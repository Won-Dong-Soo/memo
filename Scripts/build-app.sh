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

# SwiftPM이 배포 타깃(14.0)을 SDK 버전으로 기록하는 경우가 있습니다.
# 그대로 두면 AppKit이 구 SDK 빌드로 판단해 macOS 27의 네이티브 Liquid Glass
# 윈도우 컨트롤(신호등)을 켜지 않으므로, 실제 SDK 버전으로 바로잡습니다.
SDK_VERSION="$(xcrun --show-sdk-version)"
MINOS="14.0"
vtool -set-build-version macos "$MINOS" "$SDK_VERSION" -replace \
    -output "$APP/Contents/MacOS/MemoToKakao.glass" \
    "$APP/Contents/MacOS/MemoToKakao" >/dev/null
mv "$APP/Contents/MacOS/MemoToKakao.glass" "$APP/Contents/MacOS/MemoToKakao"
chmod +x "$APP/Contents/MacOS/MemoToKakao"

plutil -lint "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null
codesign --verify --strict "$APP"

echo "APP_READY $APP"
