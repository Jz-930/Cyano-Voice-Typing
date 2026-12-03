#!/bin/zsh
# 向运行中的开发版发送调试指令（Darwin 通知，只在 Debug 构建里生效），并打印随后 3 秒内的应用日志。
# 用法：Tools/system/debug.sh <指令>
# 指令：shortPaste shortAccessibility longPaste clipboardOnly demoToggle panelShow panelHide panelReset
#       anchorDock anchorMenuBar anchorMouse hotkeyDefault hotkeyComboOnly hotkeySystemReserved status
#       request.microphone request.accessibility request.inputMonitoring
set -u
[ $# -ge 1 ] || { sed -n '3,6p' "$0"; exit 1; }
WAIT="${2:-3}"  # 整数秒
notifyutil -p "com.cyano.voicetyping.dev.debug.$1"
sleep "$WAIT"
/usr/bin/log show --last "$((WAIT + 2))s" --info --debug --style compact --predicate 'subsystem == "com.cyano.voicetyping"' | grep -v "^Timestamp" | tail -20
