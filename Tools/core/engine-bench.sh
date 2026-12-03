#!/bin/zsh
# 核心线的引擎测量：用 xcodebuild（Release）构建 engine-bench，合成样本，对两个模型各跑若干个进程。
#
# 用法：Tools/core/engine-bench.sh [每项次数，默认 3] [每个模型的进程数，默认 2]
#
# 环境变量：
#   VOICE_MAIN_DIR   主检出目录，默认取本脚本所在仓库的主 worktree
#   BENCH_OUT        结果目录，默认 $VOICE_MAIN_DIR/eval-audio/core/results
#
# 样本音频和结果都写到主检出目录的 eval-audio/（不入库）。模型从 $VOICE_MAIN_DIR/models/ 读取。
set -euo pipefail

runs=${1:-3}
processes=${2:-2}
here=${0:A:h}
repo=${here:h:h}
main_dir=${VOICE_MAIN_DIR:-$(git -C "$repo" worktree list --porcelain | awk '/^worktree /{print $2; exit}')}
samples="$main_dir/eval-audio/core/samples"
out=${BENCH_OUT:-$main_dir/eval-audio/core/results}
derived="$repo/.build/engine-bench-dd"
mkdir -p "$samples" "$out"

echo "构建 engine-bench（Release）…"
(cd "$here/EngineBench" && xcodebuild build -scheme EngineBench -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" -quiet)
bench="$derived/Build/Products/Release/engine-bench"

"$bench" synth "$here/corpus.json" "$samples"

stamp=$(date +%Y%m%d-%H%M%S)
for p in $(seq 1 "$processes"); do
  # 两个模型交替跑，减少先后顺序带来的偏差
  for model in 1.7b 0.6b; do
    [[ $((p % 2)) -eq 0 ]] && model=$([[ $model == 1.7b ]] && echo 0.6b || echo 1.7b)
    log="$out/$stamp-$model-p$p.log"
    echo "== 模型 $model，第 $p 个进程 =="
    "$bench" run --model "$model" --models-root "$main_dir/models" --corpus "$here/corpus.json" \
      --samples "$samples" --runs "$runs" --out "$out/$stamp-$model-p$p.json" | tee "$log"
  done
done
echo "结果在 $out"
