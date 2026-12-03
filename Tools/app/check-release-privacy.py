#!/usr/bin/env python3
"""检查第一方 Release 入口和可执行文件。可组合三方离线产物检查。"""
import argparse
import plistlib
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE_ROOTS = (
    ROOT / "App/Sources",
    *(ROOT / f"Packages/{name}/Sources/{name}" for name in ("VoiceCore", "VoiceEngines", "SystemKit", "VoiceUI")),
)
REMOTE_CALL = re.compile(
    r"\b(?:URLSession|NSURLSession|NWConnection|NWListener|CFHTTPMessageCreateRequest|"
    r"HuggingFaceDownloader|downloadWeights|httpGet|fetchModel)\b|"
    r"\bimport\s+(?:Network|CFNetwork)\b"
)
APP_ONLY_FORBIDDEN = re.compile(
    r"\b(?:notify_register_dispatch|Process|NSPasteboard|PasteboardSnapshot|focusedValueContains|"
    r"lastDeliveredText|copyLastResult|downloadEngine|downloadModel)\b"
)
DEBUG_MARKERS = (
    b"--cyano-isolated-test",
    b"com.cyano.voicetyping.dev.debug.",
    b"DebugTriggers",
    b"DebugTextTarget",
    b"runScriptedSession",
    b"/usr/bin/say",
    b"copyLastResult",
    b"lastDeliveredText",
    b"focusedValueContains",
)


def release_lines(source):
    """排除仅在 DEBUG 编译的分支，保留其他编译条件各分支供检查。"""
    stack = []
    for line_number, line in enumerate(source.splitlines(), 1):
        directive = line.strip()
        if directive.startswith("#if "):
            condition = directive.removeprefix("#if ").strip()
            stack.append(False if condition == "DEBUG" else True if condition == "!DEBUG" else None)
        elif directive.startswith("#else") and stack:
            if stack[-1] is not None:
                stack[-1] = not stack[-1]
        elif directive == "#endif" and stack:
            stack.pop()
        elif all(active is not False for active in stack):
            yield line_number, line


def check_source():
    problems = []
    checked = 0
    for directory in SOURCE_ROOTS:
        for path in sorted(directory.rglob("*.swift")):
            checked += 1
            relative = path.relative_to(ROOT)
            lines = list(release_lines(path.read_text(encoding="utf-8")))
            code = "\n".join(line for _, line in lines if not line.lstrip().startswith("//"))
            for number, line in lines:
                if line.lstrip().startswith("//"):
                    continue
                if REMOTE_CALL.search(line) or (directory == SOURCE_ROOTS[0] and APP_ONLY_FORBIDDEN.search(line)):
                    problems.append(f"{relative}:{number} 命中受限调用")
                if "NSWorkspace.shared.open" in line and line.strip() not in {
                    'if let url = URL(string: "https://github.com/Jz-930/Cyano-Voice-Typing") { NSWorkspace.shared.open(url) }',
                    "NSWorkspace.shared.open(kind.settingsURL)",
                }:
                    problems.append(f"{relative}:{number} 新的外部打开路径需要核对")
            for call in re.finditer(r"\bfromPretrained\s*\(([^)]*)\)", code, re.DOTALL):
                if not re.search(r"\bofflineMode\s*:\s*true\b", call[1]):
                    problems.append(f"{relative} 的模型入口缺少明确离线参数")
    print(f"第一方应用路径扫描 {checked} 个 Swift 文件")
    return problems


def check_binary(bundle):
    with (bundle / "Contents/Info.plist").open("rb") as info_file:
        executable = plistlib.load(info_file)["CFBundleExecutable"]
    main_binary = bundle / "Contents/MacOS" / executable
    payload = main_binary.read_bytes()
    hits = [marker.decode() for marker in DEBUG_MARKERS if marker in payload]
    if hits:
        return [f"Release 主程序发现受限入口 {marker}" for marker in hits]
    print(f"Release 主程序的 {len(DEBUG_MARKERS)} 项调试与内容入口标记均未发现")
    return []


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", nargs="?", type=Path, help="由 xcodebuild 生成的 Release .app")
    parser.add_argument("--offline-check", type=Path, help="可选的三方产物离线检查脚本，脚本接收 .app 路径")
    args = parser.parse_args()
    if args.offline_check and not args.app:
        parser.error("--offline-check 需要 Release .app 路径")
    problems = check_source()
    if args.app:
        problems += check_binary(args.app.resolve())
    if problems:
        raise SystemExit("\n".join(problems))
    if args.offline_check:
        subprocess.run([str(args.offline_check.resolve()), str(args.app.resolve())], check=True)


if __name__ == "__main__":
    main()
