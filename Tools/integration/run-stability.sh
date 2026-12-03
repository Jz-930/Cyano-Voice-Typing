#!/bin/bash
# 用合成音频重复真实识别会话，并记录进程内存。用法：run-stability.sh <已签名的 .app> [会话数] [挂机秒数]
set -euo pipefail
export LC_ALL=C

root="$(cd "$(dirname "$0")/../.." && pwd -P)"
if [[ $# -lt 1 || $# -gt 3 || ! -d "$1" ]]; then
    printf '%s\n' '用法：run-stability.sh <已签名的 .app> [会话数] [挂机秒数]' >&2
    exit 2
fi
app="$(cd "$1" && pwd -P)"
sessions="${2:-300}"
idle_seconds="${3:-900}"
if [[ ! "$sessions" =~ ^[1-9][0-9]*$ || ! "$idle_seconds" =~ ^[1-9][0-9]*$ ]] ||
    (( idle_seconds < 30 )); then
    printf '%s\n' '会话数须为正整数，挂机至少 30 秒。' >&2
    exit 2
fi
/usr/bin/codesign --verify --strict --deep "$app"

mkdir -p "$root/build"
run="$(mktemp -d "$root/build/stability.XXXXXXXX")"
printf '稳定性记录目录：%s\n' "$run"
audio="$(mktemp -d "$run/audio.XXXXXXXX")"
trap 'rm -rf "$audio"' EXIT
/usr/bin/say -v Tingting -o "$audio/synth.aiff" "这是本地语音识别的合成测试。"
/usr/bin/afconvert -f WAVE -d LEI16@16000 -c 1 "$audio/synth.aiff" "$audio/synth.wav"

cd "$root"
xcodegen generate --quiet
derived="${CYANO_DERIVED_DATA:-$root/build/DerivedData}"
if ! xcodebuild -project CyanoVoiceTyping.xcodeproj -scheme CyanoIntegrationBench \
    -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
    build > "$run/build.log" 2>&1; then
    tail -30 "$run/build.log" >&2
    exit 1
fi

# 对这次运行显式禁止网络；派生数据和合成 WAV 均留在这个工作区。
/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
    "$derived/Build/Products/Release/CyanoIntegrationBench" "$app" "$audio/synth.wav" \
    --stress "$sessions" "$idle_seconds" 2> "$run/engine.log" |
    awk '/^(phase,|baseline,|session,|idle,|unloaded,|resumed,|complete,)/ { print; fflush() }' |
    tee "$run/memory.csv"
