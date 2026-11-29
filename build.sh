#!/bin/bash
#
# 构建 CD 抓轨.app
#   用法：./build.sh
#   产物：dist/CDRipper.app
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/.build"
APP="$ROOT/dist/CDRipper.app"
CACHE="$BUILD/modulecache"

mkdir -p "$BUILD/obj" "$CACHE" "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "→ 编译 C 底层（IOKit / CD ioctl）"
clang -c -O2 -Wall -Wextra -Wno-unused-parameter -mmacosx-version-min=14.0 \
    -o "$BUILD/obj/cd_drive.o" "$ROOT/Sources/CSD/cd_drive.c"

echo "→ 编译 Swift 应用"
SOURCES=()
while IFS= read -r file; do
    SOURCES+=("$file")
done < <(find "$ROOT/Sources/App" -name '*.swift' | sort)

xcrun swiftc -O -swift-version 5 \
    -target arm64-apple-macos14.0 \
    -Xfrontend -disable-sandbox \
    -module-cache-path "$CACHE" \
    -Xcc -fmodules-cache-path="$CACHE" \
    -import-objc-header "$ROOT/Sources/CSD/cd_drive.h" \
    -framework SwiftUI -framework AppKit -framework IOKit \
    -framework AudioToolbox -framework CoreFoundation \
    -o "$APP/Contents/MacOS/CDRipper" \
    "${SOURCES[@]}" "$BUILD/obj/cd_drive.o"

cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ROOT/Support/AppIcon.icns" ]; then
    cp "$ROOT/Support/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

# 本地 ad-hoc 签名，避免每次打开都被 Gatekeeper 拦下
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "（ad-hoc 签名失败，可忽略）"

echo "✓ 构建完成：$APP"
