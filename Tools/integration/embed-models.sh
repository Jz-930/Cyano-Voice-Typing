#!/bin/bash
# 由 Release 的 Xcode 构建阶段在签名前调用；将清单内模型复制进应用包。
set -euo pipefail
export LC_ALL=C

fail() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

manifest="${SRCROOT:?}/Tools/integration/models.sha256"
source_root="${CYANO_MODELS_SOURCE:?未指定模型源目录}"
destination="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}/Models"

[[ -d "$source_root" ]] || fail "模型源目录不存在：$source_root"
while read -r checksum relative_path; do
    [[ "$checksum" =~ ^[0-9a-f]{64}$ && "$relative_path" =~ ^aufklarer/[0-9A-Za-z._-]+/[0-9A-Za-z._-]+$ ]] ||
        fail "模型清单格式错误"
    source_file="$source_root/$relative_path"
    [[ -f "$source_file" && ! -L "$source_file" ]] ||
        fail "缺少独立的模型文件：$relative_path"
done < "$manifest"

# 先校验暂存副本。暂存目录与产物在同一卷，避免复制失败时破坏已有模型。
/bin/mkdir -p "${destination%/*}"
staging="$(/usr/bin/mktemp -d "${destination%/*}/.cyano-models.XXXXXXXX")"
trap '/bin/rm -rf "$staging"' EXIT
/bin/chmod 0755 "$staging"
while read -r _ relative_path; do
    target="$staging/$relative_path"
    /bin/mkdir -p "${target%/*}"
    /bin/cp -c "$source_root/$relative_path" "$target"
    /bin/chmod 0644 "$target"
done < "$manifest"
(cd "$staging" && /usr/bin/shasum -a 256 -c "$manifest") ||
    fail "随包模型文件与固定版本不符"
/bin/rm -rf "$destination"
/bin/mv "$staging" "$destination"
