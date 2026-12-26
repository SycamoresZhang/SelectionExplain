#!/bin/bash
# 一键编译并打包成 .app（ad-hoc 签名，本机自用）
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="dist/SelectionExplain.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/release/SelectionExplain" "$APP/Contents/MacOS/SelectionExplain"
cp "Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

codesign --force --sign - --identifier "com.sycamore.selectionexplain" "$APP"

echo "构建完成：$APP"

# 可选：./build.sh --install 同时安装/更新到 /Applications
if [ "${1:-}" = "--install" ]; then
  pkill -x SelectionExplain 2>/dev/null || true
  sleep 0.5
  rm -rf "/Applications/SelectionExplain.app"
  ditto "$APP" "/Applications/SelectionExplain.app"
  echo "已安装到 /Applications/SelectionExplain.app"
fi

echo "运行：open \"$APP\""
