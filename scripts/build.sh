#!/bin/bash
# 构建 ZaiHelper.app（单一 App：SnipRight 截图/右键助手 + 访达扩展 + DSH Computer Use 原生 helper）
# 直接使用 swiftc 编译并组装 .app，不依赖 xcodebuild / Xcode 许可证。
set -euo pipefail
cd "$(dirname "$0")/.."

# 优先使用 Xcode 自带 swiftc（含 SwiftUI 宏插件）；找不到时回退到 CLT
SWIFTC="/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
PLUG="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"
if [ ! -x "$SWIFTC" ] || [ ! -d "$SDK" ]; then
    SWIFTC="$(xcrun --find swiftc)"
    SDK="$(xcrun --show-sdk-path)"
    PLUG="$(dirname "$SWIFTC")/../lib/swift/host/plugins"
fi

TARGET="arm64-apple-macos14.0"
if [ "$(uname -m)" = "x86_64" ]; then TARGET="x86_64-apple-macos14.0"; fi

VERSION="1.0.0"
BUILD_NUMBER="1"
APP="build/ZaiHelper.app"
APPEX="$APP/Contents/PlugIns/SnipRightFinder.appex"
OBJ="build/obj"

echo "==> 清理"
rm -rf "$APP" "$OBJ" build/SnipRight.app
mkdir -p "$OBJ" "$APP/Contents/MacOS" "$APP/Contents/Resources/Templates"
mkdir -p "$APPEX/Contents/MacOS"

echo "==> 编译 CuaNative 模块（静态库）"
# 与 DSH cua-macos 的 native/Package.swift 对齐：Swift 6 语言模式、macOS 14+。
# 编译为 CuaNative 模块（Main.swift 去掉 @main，暴露 CuaNativeMain.run()），
# 由主程序 ZaiHelperMain 按 `--serve` / `--ensure-shared` 参数分发。
"$SWIFTC" -O -swift-version 6 -parse-as-library -target "$TARGET" -sdk "$SDK" -plugin-path "$PLUG" \
    -module-name CuaNative -emit-library -static \
    -emit-module -emit-module-path "$OBJ/CuaNative.swiftmodule" \
    $(find Sources/CuaNative -name '*.swift') \
    -framework AppKit -framework ApplicationServices -framework Carbon -framework CoreFoundation \
    -framework CoreGraphics -framework CryptoKit -framework ImageIO -framework ScreenCaptureKit \
    -framework Security -framework UniformTypeIdentifiers -framework IOKit \
    -o "$OBJ/libCuaNative.a"

compile_swift() {
    local module="$1"; shift
    local output="$1"; shift
    local extra=("$@")
    "$SWIFTC" -O -target "$TARGET" -sdk "$SDK" -plugin-path "$PLUG" \
        -module-name "$module" "${extra[@]}" \
        -framework AppKit -framework SwiftUI -framework ScreenCaptureKit -framework Carbon \
        -framework ServiceManagement -framework CryptoKit -framework UniformTypeIdentifiers \
        -framework Network -framework CoreImage \
        -framework QuickLookThumbnailing -framework ApplicationServices -framework CoreFoundation \
        -framework CoreGraphics -framework ImageIO -framework Security -framework IOKit \
        -framework VideoToolbox -framework CoreMedia -framework CoreVideo \
        -o "$output"
}

echo "==> 编译主程序 ZaiHelper（含 SnipRight 功能 + CUA helper）"
compile_swift ZaiHelper "$OBJ/ZaiHelper" -I "$OBJ" "$OBJ/libCuaNative.a" \
    $(find Sources/Shared Sources/App -name '*.swift')
cp "$OBJ/ZaiHelper" "$APP/Contents/MacOS/ZaiHelper"

echo "==> 编译访达扩展 SnipRightFinder"
"$SWIFTC" -O -target "$TARGET" -sdk "$SDK" -plugin-path "$PLUG" \
    -module-name SnipRightFinder -application-extension \
    $(find Sources/Shared Sources/FinderExt -name '*.swift') \
    -framework FinderSync -framework Cocoa -framework AppKit -framework UniformTypeIdentifiers \
    -o "$APPEX/Contents/MacOS/SnipRightFinder"

render_plist() {
    local src="$1" dst="$2" exec_name="$3" bundle_id="$4" product="$5"
    sed -e "s|\$(EXECUTABLE_NAME)|$exec_name|g" \
        -e "s|\$(PRODUCT_BUNDLE_IDENTIFIER)|$bundle_id|g" \
        -e "s|\$(PRODUCT_NAME)|$product|g" \
        -e "s|\$(MARKETING_VERSION)|$VERSION|g" \
        -e "s|\$(CURRENT_PROJECT_VERSION)|$BUILD_NUMBER|g" \
        -e "s|\$(MACOSX_DEPLOYMENT_TARGET)|14.0|g" \
        "$src" > "$dst"
    plutil -lint "$dst" >/dev/null
}

echo "==> 组装 App Bundle"
render_plist Resources/App-Info.plist "$APP/Contents/Info.plist" "ZaiHelper" "com.snipright.app" "ZaiHelper"
render_plist Resources/FinderExt-Info.plist "$APPEX/Contents/Info.plist" "SnipRightFinder" "com.snipright.app.finder" "SnipRightFinder"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Templates/* "$APP/Contents/Resources/Templates/"
cp ThirdParty/CuaNative/LICENSE.cua-driver ThirdParty/CuaNative/LICENSE.computer-use-icon "$APP/Contents/Resources/"

echo "==> 签名（ad-hoc）"
codesign --force --sign - --entitlements Resources/FinderExt.entitlements "$APPEX" >/dev/null
codesign --force --sign - "$APP" >/dev/null
codesign --verify --deep --strict "$APP" && echo "签名校验通过"

echo ""
echo "构建完成：$(pwd)/$APP"
echo "安装：  ./scripts/install.sh"