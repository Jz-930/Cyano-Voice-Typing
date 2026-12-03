#!/bin/zsh
# 跑 VoiceUI 的单元测试。用法：Packages/VoiceUI/Scripts/test.sh
# 一律用 xcodebuild；完整日志在仓库根的 build/voiceui-test.log。
set -u
PKG="${0:A:h:h}"
ROOT="${PKG:h:h}"
mkdir -p "$ROOT/build"
cd "$PKG"
xcodebuild -scheme VoiceUI-Package -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$ROOT/build/voiceui" test > "$ROOT/build/voiceui-test.log" 2>&1
code=$?
grep -E "error:|✘|failed|Test run with|TEST (SUCCEEDED|FAILED)|BUILD FAILED" "$ROOT/build/voiceui-test.log" | grep -v "CoreUI:" | sort -u | tail -40
exit $code
