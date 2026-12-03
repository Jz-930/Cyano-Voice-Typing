#!/bin/zsh
# 结束正在运行的开发版，再启动刚构建的版本。用法：Tools/system/run.sh [Debug|Release]
set -u
ROOT="${0:A:h:h:h}"
CONFIG="${1:-Debug}"
APP="$ROOT/build/DerivedData/Build/Products/$CONFIG/CyanoVoiceTyping.app"
[ -d "$APP" ] || { echo "找不到 $APP，先运行 Tools/system/build.sh"; exit 1; }
pkill -x CyanoVoiceTyping 2>/dev/null && sleep 0.5
open "$APP"
sleep 1
pgrep -x CyanoVoiceTyping >/dev/null && echo "已启动：$APP" || { echo "启动失败"; exit 1; }
