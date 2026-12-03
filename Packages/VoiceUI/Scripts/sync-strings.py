#!/usr/bin/env python3
"""把源码里的文案键同步进字符串目录。

用法：python3 Packages/VoiceUI/Scripts/sync-strings.py [--check]

扫描 Sources/VoiceUI 下所有 `String(localized: "…", bundle: .module)`，把键写进
Sources/VoiceUI/Resources/Localizable.xcstrings。源语言是简体中文，键就是中文原文；
已有的其他语言翻译会保留，源码里不再出现的键会标成 stale。
`--check` 只检查不写文件：目录和源码不一致时退出码为 1（可放进提交前检查）。

约定：插值一律传 String，键里对应 `%@`；字面的百分号写成 `%%`。
"""
import json
import pathlib
import re
import sys

PKG = pathlib.Path(__file__).resolve().parent.parent
SRC = PKG / "Sources" / "VoiceUI"
CATALOG = SRC / "Resources" / "Localizable.xcstrings"
CALL = re.compile(r'String\(localized:\s*"((?:[^"\\]|\\.)*)"')


def key_of(literal: str) -> str:
    """Swift 字符串字面量 → 字符串目录里的键。"""
    out, i = [], 0
    while i < len(literal):
        ch = literal[i]
        if ch == "\\" and literal[i + 1] == "(":
            depth, j = 1, i + 2
            while depth:
                depth += {"(": 1, ")": -1}.get(literal[j], 0)
                j += 1
            out.append("%@")
            i = j
        elif ch == "\\":
            out.append({"n": "\n", "t": "\t", '"': '"', "\\": "\\"}[literal[i + 1]])
            i += 2
        elif ch == "%":
            out.append("%%")
            i += 1
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def main() -> int:
    keys = set()
    for path in sorted(SRC.rglob("*.swift")):
        keys.update(key_of(m.group(1)) for m in CALL.finditer(path.read_text(encoding="utf-8")))

    catalog = json.loads(CATALOG.read_text(encoding="utf-8")) if CATALOG.exists() else {}
    old = catalog.get("strings", {})
    strings = {}
    for key in sorted(keys):
        entry = dict(old.get(key, {}))
        entry.pop("extractionState", None)
        strings[key] = entry
    for key, entry in old.items():
        if key not in keys and entry.get("localizations"):  # 有翻译的旧键留着，标 stale
            strings[key] = {**entry, "extractionState": "stale"}
    result = {"sourceLanguage": "zh-Hans", "strings": dict(sorted(strings.items())), "version": "1.0"}
    text = json.dumps(result, ensure_ascii=False, indent=2, separators=(",", " : ")) + "\n"

    if "--check" in sys.argv:
        same = CATALOG.exists() and CATALOG.read_text(encoding="utf-8") == text
        print(f"{len(keys)} 条文案，字符串目录{'一致' if same else '需要同步'}")
        return 0 if same else 1
    CATALOG.write_text(text, encoding="utf-8")
    print(f"写入 {CATALOG.relative_to(PKG)}：{len(keys)} 条文案")
    return 0


if __name__ == "__main__":
    sys.exit(main())
