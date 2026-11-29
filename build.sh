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
ARM_DEPLOY="11.0"    # Apple Silicon 从 macOS 11 开始
X86_DEPLOY="10.15"   # Intel 最低兼容到 Catalina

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
    -target "arm64-apple-macos${ARM_DEPLOY}" \
    -o "$BUILD/obj/cd_arm64.o" "$ROOT/Sources/CSD/cd_drive.c"
clang -c -O2 -Wall -Wextra -Wno-unused-parameter \
    -target "x86_64-apple-macos${X86_DEPLOY}" \
    -o "$BUILD/obj/cd_x86_64.o" "$ROOT/Sources/CSD/cd_drive.c"

SOURCES=()
while IFS= read -r file; do
    SOURCES+=("$file")
done < <(find "$ROOT/Sources/App" -name '*.swift' | sort)

build_slice() {
    local arch="$1" deploy="$2" obj="$3" out="$4"
    echo "→ 编译 Swift 应用（${arch}）"
    xcrun swiftc -O -swift-version 5 \
        -target "${arch}-apple-macos${deploy}" \
        -Xfrontend -disable-sandbox \
        -module-cache-path "$CACHE" \
        -Xcc -fmodules-cache-path="$CACHE" \
        -import-objc-header "$ROOT/Sources/CSD/cd_drive.h" \
        -framework SwiftUI -framework AppKit -framework IOKit \
        -framework AudioToolbox -framework CoreFoundation \
        -o "$out" "${SOURCES[@]}" "$obj"
}

build_slice arm64 "$ARM_DEPLOY" "$BUILD/obj/cd_arm64.o" "$BUILD/CDRipper-arm64"
build_slice x86_64 "$X86_DEPLOY" "$BUILD/obj/cd_x86_64.o" "$BUILD/CDRipper-x86_64"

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
