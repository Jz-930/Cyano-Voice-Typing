#!/bin/zsh
# 生成工程并构建应用。用法：Tools/system/build.sh [Debug|Release]
# 产物：build/DerivedData/Build/Products/<配置>/Cyano Voice Typing.app；完整日志 build/app-build.log。
set -u
ROOT="${0:A:h:h:h}"
CONFIG="${1:-Debug}"
cd "$ROOT"
xcodegen generate --quiet || exit 1
mkdir -p build
xcodebuild -project CyanoVoiceTyping.xcodeproj -scheme CyanoVoiceTyping -configuration "$CONFIG" \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData build > build/app-build.log 2>&1
code=$?
grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" build/app-build.log | grep -v "appintentsmetadataprocessor" | sort -u | tail -30
[ $code -eq 0 ] || exit $code
app="$ROOT/build/DerivedData/Build/Products/$CONFIG/Cyano Voice Typing.app"
if [[ "$CONFIG" == Release ]]; then
  "$ROOT/Tools/offline/audit-release.sh" "$app" || exit $?
fi
echo "$app"
