#!/bin/bash
# 构建可由 Finder/Launch Services 启动的调试版 .app，不安装或覆盖 /Applications。
set -euo pipefail
cd "$(dirname "$0")/.."

APP=".build/preview/AgentFleetMonitor.app"
swift build --product fleet-monitor
rtk swift build --product fleet-gemini-keychain
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/debug/fleet-monitor" "$APP/Contents/MacOS/"
rtk cp ".build/debug/fleet-gemini-keychain" "$APP/Contents/MacOS/"
cp "packaging/Info.plist" "$APP/Contents/"
cp -R ".build/debug/AgentFleetMonitor_FleetApp.bundle" "$APP/Contents/Resources/"
codesign --force --deep --sign - "$APP"
echo "预览版已就绪：$(pwd)/$APP"
echo "用 Finder 打开该 .app，或运行：open -n '$APP'"
