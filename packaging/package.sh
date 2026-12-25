#!/bin/bash
# M1c 打包：release 构建 -> 组装 .app -> 临时签名 -> zip
# 只需要 Xcode 命令行工具，不需要完整版 Xcode。
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="AgentFleetMonitor"
DIST="dist"

echo "==> release 构建…"
if [ ! -f "Sources/FleetApp/Resources/claude.png" ]; then
  echo "==> 提取 App 图标…"
  python3 packaging/extract_logos.py
fi
swift build -c release --product fleet-monitor
rtk swift build -c release --product fleet-gemini-keychain

echo "==> 组装 .app…"
rm -rf "$DIST/$APP_NAME.app"
mkdir -p "$DIST/$APP_NAME.app/Contents/MacOS" "$DIST/$APP_NAME.app/Contents/Resources"
cp ".build/release/fleet-monitor" "$DIST/$APP_NAME.app/Contents/MacOS/"
rtk cp ".build/release/fleet-gemini-keychain" "$DIST/$APP_NAME.app/Contents/MacOS/"
cp "packaging/Info.plist" "$DIST/$APP_NAME.app/Contents/"
cp "packaging/AgentFleet.icns" "$DIST/$APP_NAME.app/Contents/Resources/"
cp -R ".build/release/AgentFleetMonitor_FleetApp.bundle" "$DIST/$APP_NAME.app/Contents/Resources/"

echo "==> 临时签名（本机自用）…"
codesign --force --deep --sign - "$DIST/$APP_NAME.app"

echo "==> 打包 zip…"
cd "$DIST"
rm -f "$APP_NAME.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP_NAME.app" "$APP_NAME.zip"
cd ..

echo ""
echo "完成："
echo "  dist/$APP_NAME.app"
echo "  dist/$APP_NAME.zip"
echo ""
echo "下一步（手动）："
echo "  1. 把 dist/$APP_NAME.app 拖进 /Applications"
echo "  2. 首次启动：在 /Applications 里右键 $APP_NAME.app -> 打开（绕过 Gatekeeper）"
echo "  3. 设置页里打开“开机启动”，验证 SMAppService 生效"
