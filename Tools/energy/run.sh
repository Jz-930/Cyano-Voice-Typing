#!/bin/zsh
# 用法：run.sh build <Git 提交> [historical]、run.sh sample <提交> <baseline|baseline-preview|baseline-off|cadence|integrated|integrated-preview|integrated-off|dual|quiet|historical> [轮数] [起始轮] [full|light]、run.sh clean <提交>
set -euo pipefail

here=${0:A:h}
repo=${here:h:h}
main_dir=${CYANO_MEASURE_MAIN:-$(git -C "$repo" worktree list --porcelain | sed -n '1s/^worktree //p')}
reviews="$main_dir/coordination/codex/reviews-0.2"
models=${CYANO_MEASURE_MODELS:-"$main_dir/models"}
samples=${CYANO_MEASURE_SAMPLES:-"$main_dir/eval-audio/core/samples"}
source_revision=$(git -C "$repo" rev-parse --verify "${2:?缺少 Git 提交}^{commit}")
scratch="$repo/build/energy-$source_revision"
marker="$reviews/MEASURING"
project="$scratch/CyanoEnergyHost.xcodeproj"
historical="$scratch/DerivedData/Build/Products/Release/CyanoHistoricalCadence"
app="$scratch/DerivedData/Build/Products/Release/CyanoEnergyHost.app/Contents/MacOS/CyanoEnergyHost"

case "${1:?缺少操作}" in
  build)
    mkdir -p "$scratch/DerivedData" "$scratch/Sources"
    touch "$scratch/.metadata_never_index" "$scratch/DerivedData/.metadata_never_index"
    git -C "$repo" archive "$source_revision" Packages App/Sources/Integration/VoiceUIPanel.swift \
      App/Sources/Integration/IntegrationPoints.swift Tools/core/EngineBench/Sources/EngineBench/Corpus.swift \
      Tools/core/EngineBench/Sources/EngineBench/PreviewCadence.swift | tar -x -C "$scratch"
    cp "$here/project.yml" "$here/HistoricalCadence.swift" "$scratch/"
    cp "$here/Sources/"* "$scratch/Sources/"
    xcodegen generate --spec "$scratch/project.yml" --project "$scratch"
    controller="$scratch/Packages/VoiceCore/Sources/VoiceCore/Session/RecordingSessionController.swift"
    panel_model="$scratch/App/Sources/Integration/IntegrationPoints.swift"
    flags=()
    if rg -q 'var isCapturingAudio' "$controller" && rg -q 'var activePreviewEnabled' "$controller"; then
      flags+=(ENERGY_CAPTURE_ACTIVITY)
      if rg -q 'var captureStarted' "$panel_model" && rg -q 'var powerSaving' "$panel_model"; then
        flags+=(ENERGY_APP_POWER_HUD)
      fi
    fi
    if rg -q 'continuousPreviewInterval:' "$controller"; then
      flags+=(ENERGY_CONTINUOUS_CADENCE)
    fi
    scheme=CyanoEnergyHost
    if [[ "${3:-}" == historical ]]; then scheme=CyanoHistoricalCadence; fi
    xcodebuild build -project "$project" -scheme "$scheme" -configuration Release \
      -destination 'platform=macOS,arch=arm64' -derivedDataPath "$scratch/DerivedData" \
      -skipPackageUpdates -quiet "SWIFT_ACTIVE_COMPILATION_CONDITIONS=${flags[*]}"
    print -l -- "${flags[@]}" > "$scratch/host-capabilities"
    ;;
  sample)
    profile=${3:?缺少采样方案}
    runs=${4:-2}
    first_run=${5:-1}
    tier_filter=${6:-both}
    [[ "$tier_filter" == (both|full|light) ]] || { print -u2 '未知模型档位'; exit 2; }
    [[ "$runs" == <1-10> && "$first_run" == <1-10> ]] || { print -u2 '轮数和起始轮须在 1 到 10 之间'; exit 2; }
    last_run=$(( first_run + runs - 1 ))
    [[ -x "$app" && -d "$models" && -d "$samples" ]] || { print -u2 '缺少宿主、模型或指定的合成素材'; exit 2; }
    fixture=standard
    case "$profile" in
      baseline) modes=(preview off); states=both ;;
      baseline-preview) modes=(preview); states=both ;;
      baseline-off) modes=(off); states=both ;;
      integrated|integrated-preview|integrated-off)
        rg -qx ENERGY_APP_POWER_HUD "$scratch/host-capabilities" || { print -u2 '候选缺少正式省电浮窗'; exit 2; }
        modes=(preview)
        case "$profile" in
          integrated) modes+=(off) ;;
          integrated-off) modes=(off) ;;
        esac
        states=both
        ;;
      cadence)
        rg -qx ENERGY_CONTINUOUS_CADENCE "$scratch/host-capabilities" || { print -u2 '候选缺少持续讲话节奏接口'; exit 2; }
        modes=(preview slow); states=warm
        ;;
      dual) modes=(preview dual); states=both ;;
      quiet) modes=(preview); states=warm; fixture=quiet ;;
      historical)
        [[ -x "$historical" ]] || { print -u2 '缺少 D405 复核程序'; exit 2; }
        modes=(historical); states=warm
        ;;
      *) print -u2 '未知采样方案'; exit 2 ;;
    esac
    mkdir -p "$reviews"
    # 文件采用独占创建。看见其他构建时先等其退出，再开始采样。
    (setopt noclobber; print -r -- "$$ $profile $source_revision" > "$marker")
    trap 'rm -f -- "$marker"' EXIT
    trap 'exit 130' INT TERM HUP
    for attempt in {1..60}; do
      active_checks=("$reviews/"*-TESTING(N))
      if (( ${#active_checks} == 0 )) && ! pgrep -x xcodebuild >/dev/null; then break; fi
      if (( attempt == 60 )); then print -u2 '等候同机编译结束超时'; exit 2; fi
      sleep 2
    done
    out="$scratch/$profile"
    if [[ "${CYANO_MEASURE_SCREEN:-}" == sleeping && "$profile" != historical ]]; then out+="-sleeping"; fi
    mkdir -p "$out"
    environment="$out/environment-$first_run-$last_run.txt"
    {
      print -r -- "source=$source_revision"
      sysctl -n hw.model
      sw_vers -productVersion
      xcodebuild -version
      pmset -g batt | sed -n '1p; 2s/.*[[:space:]]\([0-9][0-9]*%\);.*/电池 \1/p'
    } >> "$environment"
    for (( run = first_run; run <= last_run; run++ )); do
      tiers=(full light)
      ordered_modes=(${modes[@]})
      if (( run % 2 == 0 )); then
        tiers=(light full)
        ordered_modes=(${(Oa)modes})
      fi
      if [[ "$profile" == dual ]]; then tiers=(full); fi
      if [[ "$profile" == quiet ]]; then tiers=(light); fi
      if [[ "$tier_filter" != both ]]; then
        (( ${tiers[(Ie)$tier_filter]} > 0 )) || { print -u2 '该采样方案不适用指定档位'; exit 2; }
        tiers=("$tier_filter")
      fi
      for mode in "${ordered_modes[@]}"; do
        for tier in "${tiers[@]}"; do
          [[ "$mode" != dual || "$tier" == full ]] || continue
          report="$out/$run-$tier-$mode.json"
          [[ ! -s "$report" ]] || continue
          print -r -- "采样 $run $tier $mode"
          if [[ "$mode" == historical ]]; then
            "$historical" "$models" "$samples" "$tier" "$report" > /dev/null
          else
            "$app" "$models" "$samples" "$tier" "$mode" "$states" "$fixture" "$report" > /dev/null
          fi
          pmset -g batt | sed -n '1p; 2s/.*[[:space:]]\([0-9][0-9]*%\);.*/电池 \1/p' >> "$environment"
        done
      done
    done
    print -r -- "$out"
    ;;
  clean)
    rm -rf -- "$scratch"
    ;;
  *)
    print -u2 '未知操作'
    exit 2
    ;;
esac
