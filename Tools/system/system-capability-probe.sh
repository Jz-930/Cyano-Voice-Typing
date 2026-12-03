#!/bin/zsh
# 默认运行无窗口的权限预检。--window 只打开独立的空白验证窗口，由本人操作。
set -euo pipefail
ROOT="${0:A:h:h:h}"
PROBE="$ROOT/Tools/system/Probe"
DERIVED="$ROOT/build/DerivedData-SystemCapabilityProbe"
LOG="$ROOT/build/system-capability-probe.log"
mkdir -p "$ROOT/build"

if (( $# > 1 )) || { (( $# == 1 )) && [[ "$1" != --window ]]; }; then
  print -u2 "用法：$0 [--window]"
  exit 2
fi

xcodegen generate --spec "$PROBE/project.yml" --project "$PROBE" > "$ROOT/build/system-capability-probe-build.log"
if ! xcodebuild -project "$PROBE/SystemCapabilityProbe.xcodeproj" -scheme SystemCapabilityProbe \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DERIVED" \
  build >> "$ROOT/build/system-capability-probe-build.log" 2>&1; then
  print -u2 "验证宿主构建失败。详见 $ROOT/build/system-capability-probe-build.log"
  exit 1
fi

APP="$DERIVED/Build/Products/Debug/SystemCapabilityProbe.app"
: > "$LOG"
if (( $# == 1 )); then
  open -n -W --stdout "$LOG" --stderr "$LOG" "$APP" --args --window
else
  if open -n -g -W --stdout "$LOG" --stderr "$LOG" "$APP" && [[ -s "$LOG" ]]; then
    print '运行身份：LaunchServices'
  else
    # 锁屏时可能无法由 LaunchServices 启动。直接执行仅能反映探针启动进程的权限。
    print '运行身份：直接执行（LaunchServices 未返回回执）'
    "$APP/Contents/MacOS/SystemCapabilityProbe" > "$LOG" 2>&1
  fi
fi
cat "$LOG"
