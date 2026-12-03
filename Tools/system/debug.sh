#!/bin/zsh
# 向运行中的开发版发送调试指令（Darwin 通知，只在 Debug 构建里生效），并打印随后 3 秒内的应用日志。
# 用法：Tools/system/debug.sh <指令>
# 指令：shortPaste shortAccessibility longPaste clipboardOnly panelShow panelHide panelReset
#       anchorDock anchorMenuBar anchorMouse hotkeyDefault hotkeyComboOnly hotkeySystemReserved status
#       request.microphone request.accessibility request.inputMonitoring
#       toggle cancel retry synthDictation engine.primary engine.lightweight engine.simulated
#       position.followCaret position.bottom
# 第二个参数是等几秒再看日志（默认 3）；synthDictation 建议 15。
set -u
[ $# -ge 1 ] || { sed -n '3,9p' "$0"; exit 1; }
WAIT="${2:-3}"  # 整数秒
notifyutil -p "com.cyano.voicetyping.dev.debug.$1"
sleep "$WAIT"
/usr/bin/log show --last "$((WAIT + 2))s" --info --debug --style compact --predicate 'subsystem == "com.cyano.voicetyping"' | grep -v "^Timestamp" | tail -20
