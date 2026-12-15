#!/bin/bash
# 编译并打包 Chrome Touch Bar（LSUIElement App Bundle）
set -euo pipefail
cd "$(dirname "$0")"

# 如果默认的 Xcode 许可证没同意，退回 Command Line Tools；有可用 Xcode 时仍优先用它。
if ! swift --version >/dev/null 2>&1; then
    export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
fi

APP_NAME="ChromeTouchBar"
BUNDLE_ID="com.longfei.chrome-touchbar"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"

echo "==> swift build (release)"
swift build -c release --product "$APP_NAME"

BIN="$(swift build -c release --show-bin-path)/$APP_NAME"

echo "==> 打包 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>            <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>     <string>Chrome Touch Bar</string>
    <key>CFBundleIdentifier</key>      <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>      <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>     <string>APPL</string>
    <key>CFBundleShortVersionString</key> <string>1.0.0</string>
    <key>CFBundleVersion</key>         <string>1</string>
    <key>LSMinimumSystemVersion</key>  <string>14.0</string>
    <key>LSUIElement</key>             <true/>
    <key>NSHighResolutionCapable</key> <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key> <true/>
</dict>
</plist>
PLIST

# 固定 designated requirement，避免 ad-hoc 签名每次重编译后 CDHash 变化，
# 导致 macOS 把系统设置里已开启的辅助功能权限判定为“不匹配”。
codesign --force --sign - \
  --requirements '=designated => identifier "com.longfei.chrome-touchbar"' \
  --timestamp=none "$APP" >/dev/null

echo "==> 完成: $APP"
echo "    启动: open $APP"
echo "    预览: $APP/Contents/MacOS/$APP_NAME --preview"
