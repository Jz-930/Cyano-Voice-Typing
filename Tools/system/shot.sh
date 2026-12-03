#!/bin/zsh
# 给运行中的开发版自己的窗口截图（只截这个窗口，不截屏幕上的其他内容）。只在 Debug 构建里可用。
# 用法：Tools/system/shot.sh <settings|onboarding|panel> <输出.png>
# 浮窗（panel）是透明窗口：这样截到的是玻璃和内容本身，看不到它压在别的窗口上的样子。
# 环境变量 SHOT_REGION=1：改为截窗口所在的那块屏幕区域（会把那块屏幕上的东西一起截进去，截图不要入库）。
set -u
[ $# -eq 2 ] || { sed -n '2,5p' "$0"; exit 1; }
notifyutil -p com.cyano.voicetyping.dev.debug.status
sleep 0.6
LINE="$(/usr/bin/log show --last 3s --info --debug --style compact --predicate 'subsystem == "com.cyano.voicetyping"' | grep "窗口：" | tail -1)"
ENTRY="$(print -r -- "$LINE" | grep -o "$1[^#|]*#[0-9]*@{{[-0-9., ]*}, {[-0-9., ]*}}" | head -1)"
[ -n "$ENTRY" ] || { echo "没找到窗口 $1（没打开，或应用没在运行）"; exit 1; }
WID="$(print -r -- "$ENTRY" | sed -E 's/.*#([0-9]+)@.*/\1/')"
if [ -n "${SHOT_REGION:-}" ]; then
  # 窗口框是左下角原点，screencapture -R 要左上角原点；用主屏高度换算。
  NUMS=(${(s: :)$(print -r -- "$ENTRY" | sed -E 's/.*@\{\{([-0-9.]+), ([-0-9.]+)\}, \{([-0-9.]+), ([-0-9.]+)\}\}/\1 \2 \3 \4/')})
  H="$(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSScreen.screens.objectAtIndex(0).frame.size.height')"
  TOP=$(( H - NUMS[2] - NUMS[4] ))
  screencapture -x -R "${NUMS[1]},${TOP},${NUMS[3]},${NUMS[4]}" "$2"
else
  screencapture -x -o -l "$WID" "$2"
fi
echo "截好：$2（窗口 $WID）"
