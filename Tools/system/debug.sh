#!/bin/zsh
# 向运行中的开发版发送调试指令（Darwin 通知，只在 Debug 构建里生效），并打印随后 3 秒内的应用日志。
# 用法：Tools/system/debug.sh <指令>
# 指令：shortPaste shortAccessibility longPaste clipboardOnly
#       hotkeyDefault hotkeyComboOnly hotkeySystemReserved status
#       request.microphone request.accessibility request.inputMonitoring
#       toggle cancel retry synthDictation engine.primary engine.lightweight engine.simulated
#       position.followCaret position.bottom idle.30 idle.60 idle.300 idle.never
#       hud.loading hud.listening hud.preview hud.previewLong hud.processing hud.typed hud.copied
#       hud.failed hud.micLost hud.hide    （不经会话直接显示浮窗的某个状态）
#       caret.mouse caret.clear             （拿鼠标位置冒充文字光标，看"跟随光标"的摆法）
#       window.settings window.onboarding window.close appearance.light appearance.dark appearance.system
#       menu.open                           （点开菜单栏菜单约 3 秒再自动关上，日志里有菜单窗口编号）
#       window.click                        （在自己的窗口里点一下，位置先写进 defaults，见 Tools/system/click.sh）
# 第二个参数是等几秒再看日志（默认 3）；synthDictation 建议 15。
set -u
[ $# -ge 1 ] || { sed -n '3,15p' "$0"; exit 1; }
WAIT="${2:-3}"  # 整数秒
notifyutil -p "com.cyano.voicetyping.dev.debug.$1"
sleep "$WAIT"
/usr/bin/log show --last "$((WAIT + 2))s" --info --debug --style compact --predicate 'subsystem == "com.cyano.voicetyping"' | grep -v "^Timestamp" | tail -20
