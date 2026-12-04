#!/bin/bash
# 用法：
#   package-release.sh release [输出父目录]   一条命令出一个版本：<输出父目录>/<提交号>/ 下的安装映像、拆分段、校验值、安装说明
#   package-release.sh build [输出父目录]     只构建并校验签名好的应用
# 输出父目录缺省为仓库根的 dist/。模型从 CYANO_MODELS_SOURCE（缺省为仓库根的 models/）取。
# 可用 CYANO_DMG_LAYOUT_TEMPLATE 指定已签名的排版模板，以免打开访达。
set -euo pipefail
export LC_ALL=C

root="$(cd "$(dirname "$0")/../.." && pwd -P)"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# 不让系统索引这个目录，并撤销其中应用的系统登记：构建、打包留下的应用副本不该出现在系统的应用列表里。
hide_from_system() {
    local directory
    for directory in "$@"; do
        [[ -d "$directory" ]] || continue
        : > "$directory/.metadata_never_index"
        /usr/bin/find "$directory" -maxdepth 6 -name '*.app' -type d -prune -exec "$lsregister" -u {} \; 2> /dev/null || true
    done
}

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
    build | release)
        [[ $# -le 2 ]] || fail "用法：$0 release|build [输出父目录]"
        parent="${2:-$root/dist}"
        ;;
    *) fail "用法：$0 release|build [输出父目录]" ;;
esac
mkdir -p "$parent"
parent="$(cd "$parent" && pwd -P)"
app_name="Cyano Voice Typing.app"

# 构建 Release 并校验，签好名的应用放进 $1 目录。
build_app() {
    local destination="$1" model_source derived
    model_source="$(cd "${CYANO_MODELS_SOURCE:-$root/models}" && pwd -P)" ||
        fail "找不到本机模型源目录"
    derived="${CYANO_DERIVED_DATA:-$root/build/DerivedData}"
    mkdir -p "$derived"
    hide_from_system "$destination" "$derived"
    (cd "$root" && xcodegen generate --quiet)
    if ! (cd "$root" && xcodebuild -project CyanoVoiceTyping.xcodeproj -scheme CyanoVoiceTyping \
        -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
        "CYANO_MODELS_SOURCE=$model_source" build) > "$destination/build.log" 2>&1; then
        tail -30 "$destination/build.log" >&2
        fail "构建日志保存在 $destination/build.log"
    fi
    hide_from_system "$derived"
    /usr/bin/ditto "$derived/Build/Products/Release/$app_name" "$destination/$app_name"
    verify_app "$destination/$app_name"
}

if [[ "$mode" == build ]]; then
    output="$(mktemp -d "$parent/CyanoVoiceTyping.XXXXXXXX")"
    hide_from_system "$output"
    build_app "$output"
    printf '已签名应用：%s\n' "$output/$app_name"
    exit 0
fi

# release：只从干净的工作区打，目录名就是提交号，已有的目录不覆盖。
[[ -z "$(git -C "$root" status --porcelain)" ]] || fail "工作区有未提交的改动"
commit="$(git -C "$root" rev-parse --short HEAD)"
output="$parent/$commit"
[[ ! -e "$output" ]] || fail "$output 已存在，不覆盖"
work="$(mktemp -d "$parent/.release-$commit.XXXXXXXX")"
: > "$work/.metadata_never_index"
mountpoint="$work/mount"
# 成功或失败都清掉工作目录里的应用副本和中间映像，只留 dist/<提交号>/ 里的最终产物。
cleanup() {
    if [[ -d "$mountpoint" ]] && /sbin/mount | grep -qF " on $mountpoint "; then
        "$lsregister" -u "$mountpoint/$app_name" 2> /dev/null || true
        /usr/bin/hdiutil detach "$mountpoint" -quiet || /usr/bin/hdiutil detach "$mountpoint" -force -quiet || true
    fi
    hide_from_system "$work"
    rm -rf "$work"
}
trap cleanup EXIT

build_app "$work"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$work/$app_name/Contents/Info.plist")"
dmg_name="Cyano Voice Typing $version.dmg"
part_base="CyanoVoiceTyping-$version.dmg"
CYANO_DERIVED_DATA="${CYANO_DERIVED_DATA:-$root/build/DerivedData}" \
    "$root/Tools/integration/make-dmg.sh" "$work/$app_name" "$work/$dmg_name"

# 挂载做好的映像，从里面再校验一遍应用和排版文件。
mkdir "$mountpoint"
/usr/bin/hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mountpoint" "$work/$dmg_name"
verify_app "$mountpoint/$app_name"
[[ "$(readlink "$mountpoint/应用程序")" == /Applications ]] || fail "映像里缺少“应用程序”快捷方式"
for file in .DS_Store .background/background.tiff .VolumeIcon.icns; do
    [[ -s "$mountpoint/$file" ]] || fail "映像里缺少 $file"
done
"$lsregister" -u "$mountpoint/$app_name" 2> /dev/null || true
/usr/bin/hdiutil detach -quiet "$mountpoint"

# 拆分段：给以后上传用，每段小于 2 GB。合并后与映像逐字节相同。
parts="$work/拆分段"
mkdir "$parts"
/usr/bin/split -a 2 -b 1800000000 "$work/$dmg_name" "$parts/$part_base.part-"
(
    cd "$parts"
    files=("$part_base".part-*)
    for file in "${files[@]}"; do
        bytes="$(/usr/bin/stat -f '%z' "$file")"
        (( bytes > 0 && bytes < 2000000000 )) || fail "分段超出大小限制：$file"
    done
    /bin/cat "${files[@]}" | /usr/bin/cmp -s - "$work/$dmg_name" || fail "分段合并后与映像不一致"
    {
        /usr/bin/shasum -a 256 "${files[@]}"
        /usr/bin/shasum -a 256 "$work/$dmg_name" | /usr/bin/awk -v name="$part_base" '{print $1 "  " name}'
    } > SHA256SUMS
)
(cd "$work" && /usr/bin/shasum -a 256 "$dmg_name" > SHA256SUMS)

# 安装说明：从模板填入版本号、提交号、映像名。
guide="$(< "$root/Tools/integration/install-guide.md")"
guide="${guide//\{\{VERSION\}\}/$version}"
guide="${guide//\{\{COMMIT\}\}/$commit}"
guide="${guide//\{\{DMG\}\}/$dmg_name}"
guide="${guide//\{\{PARTS\}\}/$part_base}"
printf '%s\n' "$guide" > "$work/安装说明.md"

mkdir "$output"
/bin/mv "$work/$dmg_name" "$work/SHA256SUMS" "$work/安装说明.md" "$work/拆分段" "$output/"
# 本次构建的 Release 产物也撤销登记；派生数据目录已标记不索引。
hide_from_system "${CYANO_DERIVED_DATA:-$root/build/DerivedData}"
printf '版本 %s（提交 %s）：%s\n' "$version" "$commit" "$output"
