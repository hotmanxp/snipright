#!/bin/bash
# 安装 SnipRight.app 到 /Applications 并注册访达扩展
set -euo pipefail
cd "$(dirname "$0")/.."

APP_SRC="build/SnipRight.app"
APP_DST="/Applications/SnipRight.app"

if [ ! -d "$APP_SRC" ]; then
    echo "未找到 $APP_SRC，请先执行 ./scripts/build.sh" >&2
    exit 1
fi

pkill -x SnipRight 2>/dev/null || true
sleep 0.5
rm -rf "$APP_DST"
cp -R "$APP_SRC" "$APP_DST"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
[ -x "$LSREGISTER" ] && "$LSREGISTER" -f "$APP_DST" || true
/usr/bin/pluginkit -a "$APP_DST/Contents/PlugIns/SnipRightFinder.appex" 2>/dev/null || true
/usr/bin/pluginkit -e use -i com.snipright.app.finder 2>/dev/null || true

open "$APP_DST"
echo "已安装到 $APP_DST 并启动。"
echo "访达扩展状态："
/usr/bin/pluginkit -m -i com.snipright.app.finder || echo "  （未注册，请在偏好设置 → 通用 中点击「启用 Finder 扩展」）"