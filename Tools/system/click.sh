#!/bin/zsh
# 在运行中的开发版自己的窗口里点一下（进程内合成鼠标事件，只在 Debug 构建里生效；不需要辅助功能权限，不碰别的应用）。
# 用法：Tools/system/click.sh <settings|onboarding|panel> <x> <y>
# 坐标单位是点，原点在窗口左上角（含标题栏）。配合 Tools/system/shot.sh 截图量位置：截图是 2 倍像素，除以 2。
set -u
[ $# -eq 3 ] || { sed -n '2,4p' "$0"; exit 1; }
defaults write com.cyano.voicetyping.dev debug.click "$1 $2 $3"
sleep 0.3
notifyutil -p com.cyano.voicetyping.dev.debug.window.click
sleep 0.6
