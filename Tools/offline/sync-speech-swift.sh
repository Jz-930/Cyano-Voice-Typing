#!/bin/zsh
# 从固定上游提交导出依赖源码。默认对比，传 --write 才更新仓库中的副本。
set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || ( $# -eq 2 && "$2" != --write ) ]]; then
    echo "用法：$0 <上游 speech-swift 的本地仓库> [--write]" >&2
    exit 2
fi

here=${0:A:h}
root=${here:h:h}
checkout=${1:A}
package="$root/Packages/SpeechSwiftOffline"
revision=acc12681e84cbeab885130fab740a8e3db95a5f1
scratch="$root/build/offline"

mkdir -p "$scratch"
stage=$(mktemp -d "$scratch/export.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
sources=()
while IFS= read -r source_path; do
    sources+=("$source_path")
done < "$here/speech-swift-sources.txt"
git -C "$checkout" archive "$revision" LICENSE "${sources[@]}" | tar -xf - -C "$stage"
(
    cd "$stage"
    export GIT_CEILING_DIRECTORIES="$scratch"
    git apply "$here/speech-swift-local.patch"
)
mkdir -p "$stage/Sources/AudioCommon/Resources"
mv "$stage/LICENSE" "$stage/Sources/AudioCommon/Resources/speech-swift-LICENSE.txt"

if [[ ${2:-} == --write ]]; then
    mkdir -p "$package/Sources"
    rsync -rc --delete "$stage/Sources/" "$package/Sources/"
else
    diff -qr "$stage/Sources" "$package/Sources"
fi
