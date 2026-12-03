#!/bin/zsh
# 运行 SystemKit 单元测试。日志写到 build/systemkit-test.log，只打印摘要。
set -u
ROOT="${0:A:h:h:h}"
mkdir -p "$ROOT/build"
cd "$ROOT/Packages/SystemKit"
xcodebuild -scheme SystemKit -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$ROOT/build/DerivedData-SystemKit" test > "$ROOT/build/systemkit-test.log" 2>&1
code=$?
grep -E "error:|✘|Test run with|TEST (SUCCEEDED|FAILED)" "$ROOT/build/systemkit-test.log" | sort -u | tail -40
exit $code
