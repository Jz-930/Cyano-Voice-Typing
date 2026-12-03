#!/bin/zsh
# 构建 VoiceUI 和演示程序。用法：Packages/VoiceUI/Scripts/build.sh
# 一律用 xcodebuild（本项目约定）；产物在仓库根的 build/voiceui/ 下，完整日志 build/voiceui-build.log。
set -u
PKG="${0:A:h:h}"
ROOT="${PKG:h:h}"
mkdir -p "$ROOT/build"
cd "$PKG"
xcodebuild -scheme VoiceUIDemo -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$ROOT/build/voiceui" build > "$ROOT/build/voiceui-build.log" 2>&1
code=$?
grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" "$ROOT/build/voiceui-build.log" | grep -v "appintentsmetadataprocessor" | sort -u | tail -40
[ $code -eq 0 ] && echo "$ROOT/build/voiceui/Build/Products/Debug/VoiceUIDemo"
exit $code
