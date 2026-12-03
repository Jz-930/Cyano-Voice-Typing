#!/bin/zsh
# 启动刚构建的版本。为验证隔离 Debug 进程，显式加 --cyano-isolated-test。
set -eu
ROOT="${0:A:h:h:h}"
CONFIG="${1:-Debug}"
APP="$ROOT/build/DerivedData/Build/Products/$CONFIG/Cyano Voice Typing.app"
if [[ "$CONFIG" != Debug && "$CONFIG" != Release ]] || (( $# > 2 )); then
  print -u2 -- "用法：$0 [Debug|Release] [--cyano-isolated-test]"
  exit 2
fi
if [[ ! -d "$APP" ]]; then
  print -u2 -- "找不到 $APP，请先构建。"
  exit 1
fi
if (( $# == 2 )); then
  if [[ "$CONFIG" != Debug || "$2" != --cyano-isolated-test ]]; then
    print -u2 -- "隔离模式只适用于 Debug 构建。"
    exit 2
  fi
  print -- "隔离进程 PID $$"
  exec "$APP/Contents/MacOS/CyanoVoiceTyping" --cyano-isolated-test
fi
/usr/bin/open "$APP"
