#!/bin/zsh
# 只向指定 PID 的隔离 Debug 进程发通知，并打印该进程的 Cyano 日志。
# 用法：Tools/system/debug.sh <PID> <指令> [等待秒数]
set -eu
if (( $# < 2 || $# > 3 )); then
  print -u2 -- "用法：$0 <隔离进程 PID> <指令> [等待秒数]"
  print -u2 -- "先运行 Tools/system/run.sh Debug --cyano-isolated-test。"
  exit 2
fi
APP_PID="$1"
ACTION="$2"
WAIT_SECONDS="${3:-3}"
if [[ "$APP_PID" != <1-> || "$WAIT_SECONDS" != <0-60> ]]; then
  print -u2 -- "PID 必须是正整数，等待时间只能为 0—60 秒。"
  exit 2
fi
case "$ACTION" in
  status|selfCheckSettings|selfCheckRecordingStart|synthDictation|cancel|quit|hotkeySystemReserved|\
  engine.primary|engine.lightweight|engine.simulated|idle.30|idle.60|idle.never|\
  hud.loading|hud.listening|hud.preview|hud.previewLong|hud.processing|hud.typed|hud.copied|hud.copiedComposing|hud.copiedTarget|hud.empty|hud.failed|hud.micLost|hud.hide|\
  caret.above|caret.below|caret.clear|appearance.light|appearance.dark|appearance.system|\
  window.settings|window.onboarding|window.close)
    ;;
  *)
    print -u2 -- "不支持的隔离指令：$ACTION"
    exit 2
    ;;
esac
APP_COMMAND=$(/bin/ps -p "$APP_PID" -o command= || :)
if [[ "$APP_COMMAND" != *"/CyanoVoiceTyping --cyano-isolated-test" ]]; then
  print -u2 -- "PID $APP_PID 不是以 --cyano-isolated-test 启动的 Cyano 进程。"
  exit 2
fi
/usr/bin/notifyutil -p "com.cyano.voicetyping.dev.debug.$APP_PID.$ACTION"
/bin/sleep "$WAIT_SECONDS"
/usr/bin/log show --last "$((WAIT_SECONDS + 2))s" --style compact \
  --predicate "processIdentifier == $APP_PID AND subsystem == 'com.cyano.voicetyping'" |
  /usr/bin/tail -20
