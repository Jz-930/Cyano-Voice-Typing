#!/bin/bash
# 用法：package-release.sh build [输出父目录] | split <已签名应用> [输出父目录]
set -euo pipefail
export LC_ALL=C

root="$(cd "$(dirname "$0")/../.." && pwd -P)"

fail() {
    printf '打包失败：%s\n' "$*" >&2
    exit 1
}

verify_app() {
    local app="$1"
    local contents="$app/Contents"
    local resources="$contents/Resources"
    local executable
    executable="$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$contents/Info.plist")"
    [[ "$(/usr/bin/lipo -archs "$contents/MacOS/$executable")" == arm64 ]] ||
        fail "应用可执行文件必须是 arm64"
    /usr/bin/codesign --verify --strict --deep "$app"
    /usr/bin/codesign -dv --verbose=2 "$app" 2>&1 |
        awk '/^Authority=Apple Development:/ { found=1 } END { exit !found }' ||
        fail "应用需要使用本机 Apple Development 证书签名"
    /usr/bin/codesign -d --xml --entitlements - "$app" 2>/dev/null |
        /usr/bin/env python3 -c '
import plistlib
import sys

entitlements = plistlib.loads(sys.stdin.buffer.read())
for key in ("com.apple.security.get-task-allow", "get-task-allow"):
    if entitlements.get(key, False) is not False:
        raise SystemExit("Release 签名允许调试附加：" + key)
if entitlements.get("com.apple.security.device.audio-input") is not True:
    raise SystemExit("Release 签名缺少麦克风 entitlement")
' || fail "Release entitlement 校验未通过"
    [[ -s "$resources/ThirdParty/ModelNotices.json" && -s "$resources/ThirdParty/RuntimeNotices.txt" &&
       -s "$resources/ThirdParty/Apache-2.0-Qwen3-ASR.txt" && -s "$resources/ThirdParty/MIT-Silero-VAD.txt" ]] ||
        fail "应用包缺少第三方许可材料"
    (cd "$resources/Models" && /usr/bin/shasum -a 256 -c "$root/Tools/integration/models.sha256")
    "$root/Tools/app/check-release-privacy.py" "$app" \
        --offline-check "$root/Tools/offline/audit-release.sh" ||
        fail "Release 隐私或联网审计未通过"
}

mode="${1:-}"
case "$mode" in
    build)
        [[ $# -le 2 ]] || fail "用法：$0 build [输出父目录]"
        parent="${2:-$root/dist}"
        ;;
    split)
        [[ $# -ge 2 && $# -le 3 && -d "$2" ]] || fail "用法：$0 split <已签名应用> [输出父目录]"
        app="$(cd "$2" && pwd -P)"
        parent="${3:-$root/dist}"
        ;;
    *) fail "用法：$0 build [输出父目录] | split <已签名应用> [输出父目录]" ;;
esac
mkdir -p "$parent"
parent="$(cd "$parent" && pwd -P)"
output="$(mktemp -d "$parent/CyanoVoiceTyping.XXXXXXXX")"

if [[ "$mode" == build ]]; then
    model_source="$(cd "${CYANO_MODELS_SOURCE:-$root/models}" && pwd -P)" ||
        fail "找不到本机模型源目录"
    derived="${CYANO_DERIVED_DATA:-$root/build/DerivedData}"
    cd "$root"
    xcodegen generate --quiet
    if ! xcodebuild -project CyanoVoiceTyping.xcodeproj -scheme CyanoVoiceTyping \
        -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
        "CYANO_MODELS_SOURCE=$model_source" build > "$output/build.log" 2>&1; then
        tail -30 "$output/build.log" >&2
        fail "构建日志保存在 $output/build.log"
    fi
    staging="$(mktemp -d "$output/work.XXXXXXXX")"
    trap 'rm -rf "$staging"' EXIT
    app="$staging/CyanoVoiceTyping.app"
    /usr/bin/ditto "$derived/Build/Products/Release/CyanoVoiceTyping.app" "$app"
    verify_app "$app"
    /bin/mv "$app" "$output/CyanoVoiceTyping.app"
    printf '已签名应用：%s\n' "$output/CyanoVoiceTyping.app"
    exit 0
fi

verify_app "$app"
work="$(mktemp -d "$output/work.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
parts="$work/parts"
mkdir "$parts"
archive="$work/CyanoVoiceTyping.zip"
/usr/bin/ditto -c -k --keepParent "$app" "$archive"
/usr/bin/split -a 4 -b 1800000000 "$archive" "$parts/CyanoVoiceTyping.zip.part-"
(
    cd "$parts"
    files=(CyanoVoiceTyping.zip.part-*)
    for file in "${files[@]}"; do
        bytes="$(/usr/bin/stat -f '%z' "$file")"
        (( bytes > 0 && bytes < 2000000000 )) || fail "分卷超出大小限制：$file"
    done
    /usr/bin/shasum -a 256 "${files[@]}" > SHA256SUMS
    /usr/bin/shasum -a 256 -c SHA256SUMS
    /bin/cat "${files[@]}" > "$work/joined.zip"
)
/usr/bin/cmp -s "$archive" "$work/joined.zip" || fail "合并分卷未还原原始压缩文件"
mkdir "$work/unpacked"
/usr/bin/ditto -x -k "$work/joined.zip" "$work/unpacked"
verify_app "$work/unpacked/$(basename "$app")"

cat > "$parts/安装说明.txt" <<'INSTRUCTIONS'
将所有分卷和 SHA256SUMS 放进同一个空目录。在终端进入该目录后执行下面三行。

/usr/bin/shasum -a 256 -c SHA256SUMS
LC_ALL=C /bin/bash -c 'cat CyanoVoiceTyping.zip.part-* > CyanoVoiceTyping.zip'
/usr/bin/ditto -x -k CyanoVoiceTyping.zip .

第一行显示全部 OK 后再执行后两行。将解压后的 .app 移入「应用程序」再启动。
此版使用本机 Apple Development 证书签名，供本机验收。
INSTRUCTIONS
/bin/mv "$parts" "$output/parts"
printf '分卷与安装说明：%s\n' "$output/parts"
