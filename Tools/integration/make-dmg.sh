#!/bin/zsh
# 把签好名的应用做成能拖拽安装的磁盘映像，并用签应用的同一张证书给映像签名。
# 用法：make-dmg.sh <已签名的 .app> <输出的 .dmg>
# 用 xcodegen、xcodebuild 构建背景图工具，映像使用 macOS 自带工具制作。
# 排版要让访达写进映像里的 .DS_Store，所以第一次运行时系统可能要求允许"终端"（或调用它的程序）控制"访达"。
set -euo pipefail
export LC_ALL=C

fail() {
    print -u2 -- "做映像失败：$*"
    exit 1
}

[[ $# -eq 2 && -d "$1" && "$2" == *.dmg ]] || fail "用法：$0 <已签名的 .app> <输出的 .dmg>"
root="${0:A:h:h:h}"
app="${1:A}"
output="${2:A}"
[[ ! -e "$output" ]] || fail "输出已存在：$output"

app_name="${app:t}"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")"
volume_name="Cyano Voice Typing $version"
folder_link="应用程序"

# 和 dmg-background.swift 的布局一致：窗口内容 640 × 400 点，两个图标的中心。
window_width=640
window_height=400
titlebar_height=32
app_x=170
folder_x=470
icon_y=190

lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
work="$(mktemp -d "${output:h}/.make-dmg.XXXXXXXX")"
: > "$work/.metadata_never_index"
mountpoint="$work/mount"
# 成功或失败都卸载、清掉中间映像；挂载期间访达会把里面的应用登记给系统，卸载前撤销。
cleanup() {
    if [[ -d "$mountpoint" ]] && /sbin/mount | grep -qF " on $mountpoint "; then
        "$lsregister" -u "$mountpoint/$app_name" 2> /dev/null || true
        /usr/bin/hdiutil detach "$mountpoint" -quiet || /usr/bin/hdiutil detach "$mountpoint" -force -quiet || true
    fi
    /bin/rm -rf "$work"
}
trap cleanup EXIT

# 1. 背景图（1x 和 2x 合成一张 TIFF，视网膜屏上不糊）和卷图标。
derived="${CYANO_DERIVED_DATA:-$work/DerivedData}"
[[ "$derived" == /* ]] || derived="$root/$derived"
mkdir -p "$derived"
: > "$derived/.metadata_never_index"
if ! (cd "$root" && xcodegen generate --quiet &&
    xcodebuild -project CyanoVoiceTyping.xcodeproj -scheme CyanoDMGBackground \
        -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" build
) > "$work/background-build.log" 2>&1; then
    tail -30 "$work/background-build.log" >&2
    fail "背景图工具构建失败"
fi
"$derived/Build/Products/Release/CyanoDMGBackground" "$work"
/usr/bin/tiffutil -cathidpicheck "$work/background.png" "$work/background@2x.png" -out "$work/background.tiff" 2> /dev/null

iconset="$work/VolumeIcon.iconset"
mkdir "$iconset"
icons="$root/App/Resources/Assets.xcassets/AppIcon.appiconset"
for pair in 16:icon-16 32:icon-32 128:icon-128 256:icon-256 512:icon-512; do
    side="${pair%%:*}"
    /bin/cp "$icons/${pair#*:}.png" "$iconset/icon_${side}x${side}.png"
done
for pair in 16:icon-32 32:icon-64 128:icon-256 256:icon-512 512:icon-1024; do
    side="${pair%%:*}"
    /bin/cp "$icons/${pair#*:}.png" "$iconset/icon_${side}x${side}@2x.png"
done
/usr/bin/iconutil -c icns "$iconset" -o "$work/VolumeIcon.icns"

# 2. 可写的空白映像。hdiutil 的 m 按十进制兆计，HFS+ 本身也占地方，余量按一成加 300 MB 留足；
#    压成只读映像时空白部分不占体积。
app_kib="$(/usr/bin/du -A -sk "$app" | /usr/bin/awk '{print $1}')"
size_mb=$(( app_kib * 1024 * 11 / 10 / 1000000 + 300 ))
/usr/bin/hdiutil create -quiet -size "${size_mb}m" -fs HFS+ -volname "$volume_name" -type UDIF "$work/rw.dmg"
mkdir "$mountpoint"
/usr/bin/hdiutil attach -quiet -readwrite -noverify -nobrowse -noautoopen -mountpoint "$mountpoint" "$work/rw.dmg"
# 制作期间不让系统索引这个卷，卸载前再去掉标记，最终映像里不带它。
: > "$mountpoint/.metadata_never_index"

# 3. 放进应用、"应用程序"快捷方式、背景和卷图标。
/usr/bin/ditto "$app" "$mountpoint/$app_name"
# ditto 写满磁盘时不一定返回失败，复制完先核对签名，缺文件就停。
/usr/bin/codesign --verify --strict --deep "$mountpoint/$app_name" || fail "复制进映像的应用不完整"
/bin/ln -s /Applications "$mountpoint/$folder_link"
mkdir "$mountpoint/.background"
/bin/cp "$work/background.tiff" "$mountpoint/.background/background.tiff"
/usr/bin/SetFile -a V "$mountpoint/.background"

# 4. 让访达排版：窗口大小、去掉工具栏、图标大小和位置、背景图。结果写进映像根目录的 .DS_Store。
/usr/bin/osascript - "$mountpoint" "$app_name" "$folder_link" \
    "$window_width" "$(( window_height + titlebar_height ))" "$app_x" "$folder_x" "$icon_y" <<'APPLESCRIPT'
on run argv
    set mountPath to item 1 of argv
    set appName to item 2 of argv
    set folderName to item 3 of argv
    set windowWidth to (item 4 of argv) as integer
    set windowHeight to (item 5 of argv) as integer
    set appX to (item 6 of argv) as integer
    set folderX to (item 7 of argv) as integer
    set iconY to (item 8 of argv) as integer
    tell application "Finder"
        set theDisk to (POSIX file mountPath) as alias
        open theDisk
        set theWindow to container window of theDisk
        set current view of theWindow to icon view
        set toolbar visible of theWindow to false
        set statusbar visible of theWindow to false
        set bounds of theWindow to {200, 120, 200 + windowWidth, 120 + windowHeight}
        set viewOptions to icon view options of theWindow
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 128
        set text size of viewOptions to 13
        set label position of viewOptions to bottom
        set shows item info of viewOptions to false
        set shows icon preview of viewOptions to false
        set background picture of viewOptions to file ".background:background.tiff" of theDisk
        set position of item appName of theDisk to {appX, iconY}
        set position of item folderName of theDisk to {folderX, iconY}
        close theWindow
        open theDisk
        delay 1
        set bounds of container window of theDisk to {200, 120, 200 + windowWidth, 120 + windowHeight}
        update theDisk without registering applications
        delay 2
        close container window of theDisk
    end tell
end run
APPLESCRIPT

# 访达写 .DS_Store 是异步的，等它落盘。
for _ in {1..20}; do
    [[ -s "$mountpoint/.DS_Store" ]] && break
    sleep 0.5
done
[[ -s "$mountpoint/.DS_Store" ]] || fail "访达没有写下排版（.DS_Store）"

# 卷图标放在排版之后：访达打开、刷新卷时会清掉自定义卷图标（macOS 27.2 实测）。
/bin/cp "$work/VolumeIcon.icns" "$mountpoint/.VolumeIcon.icns"
/usr/bin/SetFile -a V "$mountpoint/.VolumeIcon.icns"
/usr/bin/SetFile -a C "$mountpoint"
/bin/rm -rf "$mountpoint/.fseventsd" "$mountpoint/.Trashes" "$mountpoint/.Spotlight-V100" \
    "$mountpoint/.metadata_never_index"
"$lsregister" -u "$mountpoint/$app_name" 2> /dev/null || true
/bin/chmod -Rf go-w "$mountpoint" 2> /dev/null || true
/bin/sync
/usr/bin/hdiutil detach -quiet "$mountpoint" || /usr/bin/hdiutil detach -quiet -force "$mountpoint"

# 5. 压成只读映像（lzfse），用签应用的那张证书签名。
/usr/bin/hdiutil convert -quiet "$work/rw.dmg" -format ULFO -o "$work/final.dmg"
identity="$(cd "$work" && /usr/bin/codesign -d --extract-certificates="$work/cert" "$app" 2> /dev/null &&
    /usr/bin/shasum -a 1 "$work/cert0" | /usr/bin/awk '{print toupper($1)}')"
[[ -n "$identity" ]] || fail "取不到应用的签名证书"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")"
/usr/bin/codesign --sign "$identity" --identifier "$bundle_id.dmg" --timestamp=none "$work/final.dmg"
/usr/bin/codesign --verify --strict "$work/final.dmg"
/usr/bin/hdiutil verify -quiet "$work/final.dmg"
/bin/mv "$work/final.dmg" "$output"
print -- "映像：$output"
