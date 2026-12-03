#!/bin/zsh
# 启动演示程序、等一会儿、给它的窗口截一张或一串图，然后退出。用于截图自查。
# 用法：Scripts/shot.sh <输出前缀> <等待秒数> <张数> <间隔秒数> [演示程序参数…]
# 例：  Scripts/shot.sh /tmp/hud-loading 1.2 1 0 --state 0 --appearance dark
# 只截演示程序自己的窗口（screencapture -l），不截屏幕上的其他内容。先运行 Scripts/build.sh。
# 环境变量 SHOT_REGION=1：改为截演示窗口所在的屏幕区域（配合 --panel，把浮在上面的真浮窗一起截进来）。
# 注意：区域截图会把那块屏幕上的东西都截进去；演示窗口若被挪走或没完全显示，截到的就是桌面上别的内容。
# 只在自己看得见屏幕、确认那块区域只有演示窗口时用，截图不要入库。
set -u
PKG="${0:A:h:h}"
BIN="${PKG:h:h}/build/voiceui/Build/Products/Debug/VoiceUIDemo"
OUT="$1"; WAIT="$2"; COUNT="$3"; GAP="$4"; shift 4
IDFILE="$(mktemp -t voiceui-demo-window)"
: > "$IDFILE"
"$BIN" --window-id-file "$IDFILE" "$@" > /dev/null 2>&1 &
PID=$!
for _ in {1..50}; do [ -s "$IDFILE" ] && break; sleep 0.1; done
WID="$(sed -n 1p "$IDFILE")"; REGION="$(sed -n 2p "$IDFILE")"; rm -f "$IDFILE"
if [ -z "$WID" ]; then echo "没拿到窗口编号"; kill $PID 2>/dev/null; exit 1; fi
sleep "$WAIT"
for i in $(seq 1 "$COUNT"); do
  if [ "$COUNT" -eq 1 ]; then f="$OUT.png"; else f="$OUT-$(printf %02d "$i").png"; fi
  if [ -n "${SHOT_REGION:-}" ] && [ -n "$REGION" ]; then screencapture -x -R "$REGION" "$f"; else screencapture -x -o -l "$WID" "$f"; fi
  [ "$i" -lt "$COUNT" ] && sleep "$GAP"
done
kill $PID 2>/dev/null
wait $PID 2>/dev/null
echo "截好：$OUT ($COUNT 张)"
