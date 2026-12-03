#!/bin/zsh
# 只截指定隔离进程的应用窗口。用法：Tools/system/shot.sh <PID> <settings|onboarding|panel> <输出.png>
set -eu
if (( $# != 3 )); then
  print -u2 -- "用法：$0 <隔离进程 PID> <settings|onboarding|panel> <输出.png>"
  exit 2
fi
case "$2" in
  settings|onboarding|panel) ;;
  *) print -u2 -- "仅支持设置、引导或浮窗。"; exit 2 ;;
esac
ROOT="${0:A:h}"
WINDOW=$("$ROOT/debug.sh" "$1" status 1 | /usr/bin/sed -nE "s/.*窗口=.*$2#([0-9]+).*/\1/p" | /usr/bin/tail -1)
if [[ -z "$WINDOW" ]]; then
  print -u2 -- "找不到指定隔离进程的 $2 窗口。"
  exit 1
fi
SCREEN=$(/usr/bin/osascript -l JavaScript -e '
    ObjC.import("CoreGraphics");
    ObjC.bindFunction("CGPreflightScreenCaptureAccess", ["bool", []]);
    const session = ObjC.deepUnwrap($.CGSessionCopyCurrentDictionary());
    session && !session.CGSSessionScreenIsLocked && $.CGPreflightScreenCaptureAccess() ? "ready" : "unavailable"
')
if [[ "$SCREEN" != ready ]]; then
  print -u2 -- "会话已锁定或未获得窗口截图权限。"
  exit 1
fi
/usr/sbin/screencapture -x -o -l "$WINDOW" "$3"
