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
PROBE_OUTPUT="$(mktemp -d "$ROOT/build/system-capability-probe.XXXXXX")"
trap 'rm -f "$PROBE_OUTPUT/stdout" "$PROBE_OUTPUT/stderr"; rmdir "$PROBE_OUTPUT"' EXIT
if (( $# == 1 )); then
  open -n -W --stdout "$PROBE_OUTPUT/stdout" --stderr "$PROBE_OUTPUT/stderr" "$APP" --args --window
elif open -n -g -W --stdout "$PROBE_OUTPUT/stdout" --stderr "$PROBE_OUTPUT/stderr" "$APP" && [[ -s "$PROBE_OUTPUT/stdout" ]]; then
  print '运行身份：LaunchServices'
else
  # 锁屏时可能无法由 LaunchServices 启动。直接执行仅能反映探针启动进程的权限。
  print '运行身份：直接执行（LaunchServices 未返回回执）'
  "$APP/Contents/MacOS/SystemCapabilityProbe" > "$PROBE_OUTPUT/stdout" 2> "$PROBE_OUTPUT/stderr"
fi
cat "$PROBE_OUTPUT/stdout" "$PROBE_OUTPUT/stderr" > "$LOG"
cat "$LOG"
