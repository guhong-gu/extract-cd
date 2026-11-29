#!/bin/bash
#
# 构建 CD 抓轨.app（Universal 2：Apple Silicon + Intel）
#   用法：./build.sh
#   产物：dist/CDRipper.app
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/.build"
APP="$ROOT/dist/CDRipper.app"
CACHE="$BUILD/modulecache"
DEPLOY="12.0"   # 最低支持 macOS 12 Monterey

mkdir -p "$BUILD/obj" "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 工程目录被移动/重命名后，旧的模块缓存会失效，这里自动清理
STAMP="$BUILD/.root-path"
if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" != "$ROOT" ]; then
    echo "→ 工程目录已移动，清理模块缓存"
    rm -rf "$CACHE"
fi
mkdir -p "$CACHE"
printf '%s' "$ROOT" > "$STAMP"

echo "→ 编译 C 底层（arm64 + x86_64）"
clang -c -O2 -Wall -Wextra -Wno-unused-parameter \
    -target "arm64-apple-macos${DEPLOY}" \
    -o "$BUILD/obj/cd_arm64.o" "$ROOT/Sources/CSD/cd_drive.c"
clang -c -O2 -Wall -Wextra -Wno-unused-parameter \
    -target "x86_64-apple-macos${DEPLOY}" \
    -o "$BUILD/obj/cd_x86_64.o" "$ROOT/Sources/CSD/cd_drive.c"

SOURCES=()
while IFS= read -r file; do
    SOURCES+=("$file")
done < <(find "$ROOT/Sources/App" -name '*.swift' | sort)

build_slice() {
    local arch="$1" obj="$2" out="$3"
    echo "→ 编译 Swift 应用（${arch}）"
    xcrun swiftc -O -swift-version 5 \
        -target "${arch}-apple-macos${DEPLOY}" \
        -Xfrontend -disable-sandbox \
        -module-cache-path "$CACHE" \
        -Xcc -fmodules-cache-path="$CACHE" \
        -import-objc-header "$ROOT/Sources/CSD/cd_drive.h" \
        -framework SwiftUI -framework AppKit -framework IOKit \
        -framework AudioToolbox -framework CoreFoundation \
        -o "$out" "${SOURCES[@]}" "$obj"
}

build_slice arm64 "$BUILD/obj/cd_arm64.o" "$BUILD/CDRipper-arm64"
build_slice x86_64 "$BUILD/obj/cd_x86_64.o" "$BUILD/CDRipper-x86_64"

echo "→ 合并为 Universal 2"
lipo -create -output "$APP/Contents/MacOS/CDRipper" \
    "$BUILD/CDRipper-arm64" "$BUILD/CDRipper-x86_64"
lipo -info "$APP/Contents/MacOS/CDRipper"

cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ROOT/Support/AppIcon.icns" ]; then
    cp "$ROOT/Support/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

# 本地 ad-hoc 签名，避免每次打开都被 Gatekeeper 拦下
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "（ad-hoc 签名失败，可忽略）"

echo "✓ 构建完成：$APP"
