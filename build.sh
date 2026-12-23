#!/bin/bash
#
# 构建 Extract CD 的两个安装包
#   arm64  : SwiftUI 版（macOS 11.0+）
#   x86_64 : Objective-C / AppKit 兼容版（macOS 10.11+）
#
#   用法：./build.sh            # 构建两个 DMG
#         ./build.sh arm64      # 只构建 Apple Silicon
#         ./build.sh x86_64     # 只构建 Intel
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/.build"
DIST="$ROOT/dist"
CACHE="$BUILD/modulecache"

ARM_DEPLOY="11.0"
X86_DEPLOY="10.11"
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

SWIFT_SOURCES=()
while IFS= read -r file; do
    SWIFT_SOURCES+=("$file")
done < <(find "$ROOT/Sources/App" -name '*.swift' | sort)

LEGACY_SOURCES=()
while IFS= read -r file; do
    LEGACY_SOURCES+=("$file")
done < <(find "$ROOT/Sources/Legacy" -name '*.m' | sort)

APP_PATH=""

package_dmg() {
    local arch="$1" label="$2" app="$3"
    local out="$DIST/ExtractCD-${VERSION}-${arch}.dmg"
    local display="Extract CD"
    local pkg="$BUILD/pkg-$arch"

    rm -f "$out"
    rm -rf "$pkg"
    mkdir -p "$pkg"
    ditto "$app" "$pkg/$display.app"
    printf 'APPL????' > "$pkg/$display.app/Contents/PkgInfo"
    app="$pkg/$display.app"

    # 有 dmgbuild 时生成带背景/图标布局的精美 DMG；否则退回普通 DMG
    local pythonpath="$ROOT/.build/pylibs"
    if PYTHONPATH="$pythonpath" python3 -c "import dmgbuild" >/dev/null 2>&1; then
        local settings="$BUILD/dmg-${arch}.py"
        cat > "$settings" <<EOF
appname = "Extract CD"
volume_name = "${label}"
format = "UDZO"
files = ["${app}", "${ROOT}/Support/首次打开必读.txt"]
symlinks = {"Applications": "/Applications"}
background = "${ROOT}/Support/dmg-background.png"
icon = "${ROOT}/Support/AppIcon.icns"
icon_locations = {"${display}.app": (160, 195), "Applications": (480, 195), "首次打开必读.txt": (320, 342)}
window_rect = ((200, 140), (640, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
arrange_by = None
label_pos = "bottom"
EOF
        echo "→ 打包 ${out}（带背景）"
        PYTHONPATH="$pythonpath" python3 -m dmgbuild -s "$settings" "$label" "$out" >/dev/null
    else
        local stage="$BUILD/dmg-$arch"
        rm -rf "$stage"
        mkdir -p "$stage"
        ditto "$app" "$stage/$display.app"
        cp "${ROOT}/Support/首次打开必读.txt" "$stage/首次打开必读.txt"
        ln -s /Applications "$stage/Applications"
        echo "→ 打包 ${out}（普通布局，安装 dmgbuild 可获得背景）"
        hdiutil create -quiet -volname "$label" -srcfolder "$stage" \
            -fs HFS+ -format UDZO -ov "$out"
    fi
    echo "✓ $out"
}

build_pkg() {
    local arch="$1" app="$2"
    local payload="$BUILD/pkg-root-$arch"
    local out="$DIST/ExtractCD-${VERSION}-${arch}.pkg"

    rm -rf "$payload" "$out"
    mkdir -p "$payload/Applications"
    ditto "$app" "$payload/Applications/Extract CD.app"

    echo "→ 生成安装包 ${out}"
    pkgbuild --root "$payload" \
        --identifier "com.guhong.cdripper.pkg.${arch}" \
        --version "$VERSION" \
        --scripts "$ROOT/Support/pkg-scripts" \
        --install-location "/" \
        "$out" >/dev/null
    echo "✓ ${out}"
}

build_arm64() {
    echo "→ 编译 arm64 SwiftUI 版（最低 macOS ${ARM_DEPLOY}）"
    local app="$BUILD/app-arm64/CDRipper.app"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

    clang -c -O2 -Wall -Wextra -Wno-unused-parameter \
        -target "arm64-apple-macos${ARM_DEPLOY}" \
        -o "$BUILD/obj/cd_arm64.o" "$ROOT/Sources/CSD/cd_drive.c"

    xcrun swiftc -O -swift-version 5 \
        -target "arm64-apple-macos${ARM_DEPLOY}" \
        -Xfrontend -disable-sandbox \
        -module-cache-path "$CACHE" \
        -Xcc -fmodules-cache-path="$CACHE" \
        -import-objc-header "$ROOT/Sources/CSD/cd_drive.h" \
        -framework SwiftUI -framework AppKit -framework IOKit \
        -framework AudioToolbox -framework CoreFoundation \
        -o "$app/Contents/MacOS/CDRipper" \
        "${SWIFT_SOURCES[@]}" "$BUILD/obj/cd_arm64.o"

    cp "$ROOT/Support/Info.plist" "$app/Contents/Info.plist"
    cp "$ROOT/Support/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns" 2>/dev/null || true
    codesign --force --sign - "$app" >/dev/null 2>&1 || echo "（ad-hoc 签名失败，可忽略）"
    APP_PATH="$app"
    package_dmg arm64 "Extract CD $VERSION (Apple Silicon)" "$app"
}

build_x86_64() {
    echo "→ 编译 x86_64 AppKit 兼容版（最低 macOS ${X86_DEPLOY}）"
    local app="$BUILD/app-x86_64/CDRipper.app"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

    clang -c -O2 -Wall -Wextra -Wno-unused-parameter \
        -target "x86_64-apple-macos${X86_DEPLOY}" \
        -o "$BUILD/obj/cd_x86_64.o" "$ROOT/Sources/CSD/cd_drive.c"

    clang -fobjc-arc -O2 -Wall \
        -target "x86_64-apple-macos${X86_DEPLOY}" \
        -mmacosx-version-min="${X86_DEPLOY}" \
        -I"$ROOT/Sources/CSD" \
        -o "$app/Contents/MacOS/CDRipper" \
        "${LEGACY_SOURCES[@]}" "$BUILD/obj/cd_x86_64.o" \
        -framework Cocoa -framework AudioToolbox -framework IOKit -framework QuartzCore -framework ImageIO \
        -framework AVFoundation -weak_framework UserNotifications

    cp "$ROOT/Support/Info-Legacy.plist" "$app/Contents/Info.plist"
    cp "$ROOT/Support/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns" 2>/dev/null || true
    codesign --force --sign - "$app" >/dev/null 2>&1 || echo "（ad-hoc 签名失败，可忽略）"
    APP_PATH="$app"
    package_dmg x86_64 "Extract CD $VERSION (Intel)" "$app"
}

case "$MODE" in
    arm64)  build_arm64 ;;
    x86_64) build_x86_64 ;;
    both)   build_arm64; build_x86_64 ;;
    *)      echo "用法：./build.sh [both|arm64|x86_64]"; exit 1 ;;
esac

echo "完成。安装包在 $DIST"
