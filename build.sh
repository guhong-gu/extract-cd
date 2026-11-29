#!/bin/bash
#
# 构建 CD 抓轨.app 的按架构安装包（DMG）
#   用法：./build.sh            # 同时构建 arm64 + x86_64 两个 DMG
#         ./build.sh arm64      # 只构建 Apple Silicon
#         ./build.sh x86_64     # 只构建 Intel
#   产物：dist/CDRipper-<版本>-arm64.dmg
#         dist/CDRipper-<版本>-x86_64.dmg
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/.build"
DIST="$ROOT/dist"
CACHE="$BUILD/modulecache"

ARM_DEPLOY="11.0"    # Apple Silicon 从 macOS 11 开始
X86_DEPLOY="10.15"   # Intel 最低兼容到 Catalina
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Support/Info.plist")"
MODE="${1:-both}"

mkdir -p "$BUILD/obj" "$DIST"

# 工程目录被移动/重命名后，旧的模块缓存会失效，这里自动清理
STAMP="$BUILD/.root-path"
if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" != "$ROOT" ]; then
    echo "→ 工程目录已移动，清理模块缓存"
    rm -rf "$CACHE"
fi
mkdir -p "$CACHE"
printf '%s' "$ROOT" > "$STAMP"

SOURCES=()
while IFS= read -r file; do
    SOURCES+=("$file")
done < <(find "$ROOT/Sources/App" -name '*.swift' | sort)

APP_PATH=""

build_slice() {
    local arch="$1" deploy="$2"
    echo "→ 编译 ${arch}（最低 macOS ${deploy}）"

    local outdir="$BUILD/app-$arch"
    local app="$outdir/CDRipper.app"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

    clang -c -O2 -Wall -Wextra -Wno-unused-parameter \
        -target "${arch}-apple-macos${deploy}" \
        -o "$BUILD/obj/cd_${arch}.o" "$ROOT/Sources/CSD/cd_drive.c"

    xcrun swiftc -O -swift-version 5 \
        -target "${arch}-apple-macos${deploy}" \
        -Xfrontend -disable-sandbox \
        -module-cache-path "$CACHE" \
        -Xcc -fmodules-cache-path="$CACHE" \
        -import-objc-header "$ROOT/Sources/CSD/cd_drive.h" \
        -framework SwiftUI -framework AppKit -framework IOKit \
        -framework AudioToolbox -framework CoreFoundation \
        -o "$app/Contents/MacOS/CDRipper" \
        "${SOURCES[@]}" "$BUILD/obj/cd_${arch}.o"

    cp "$ROOT/Support/Info.plist" "$app/Contents/Info.plist"
    if [ -f "$ROOT/Support/AppIcon.icns" ]; then
        cp "$ROOT/Support/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
    fi

    # 本地 ad-hoc 签名
    codesign --force --sign - "$app" >/dev/null 2>&1 || echo "（ad-hoc 签名失败，可忽略）"

    APP_PATH="$app"
}

package_dmg() {
    local arch="$1" label="$2" app="$3"
    local stage="$BUILD/dmg-$arch"
    local out="$DIST/CDRipper-${VERSION}-${arch}.dmg"

    rm -rf "$stage"
    mkdir -p "$stage"
    ditto "$app" "$stage/CDRipper.app"
    ln -s /Applications "$stage/Applications"

    rm -f "$out"
    echo "→ 打包 $out"
    hdiutil create -quiet -volname "$label" -srcfolder "$stage" \
        -fs HFS+ -format UDZO -ov "$out"
    echo "✓ $out"
}

build_dmg() {
    local arch="$1" deploy="$2" label="$3"
    build_slice "$arch" "$deploy"
    package_dmg "$arch" "$label" "$APP_PATH"
}

case "$MODE" in
    arm64)
        build_dmg arm64 "$ARM_DEPLOY" "CD 抓轨 $VERSION (Apple Silicon)"
        ;;
    x86_64)
        build_dmg x86_64 "$X86_DEPLOY" "CD 抓轨 $VERSION (Intel)"
        ;;
    both)
        build_dmg arm64 "$ARM_DEPLOY" "CD 抓轨 $VERSION (Apple Silicon)"
        build_dmg x86_64 "$X86_DEPLOY" "CD 抓轨 $VERSION (Intel)"
        ;;
    *)
        echo "用法：./build.sh [both|arm64|x86_64]"
        exit 1
        ;;
esac

echo "完成。安装包在 $DIST"
