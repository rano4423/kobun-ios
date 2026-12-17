#!/usr/bin/env python3
"""Android版 Translator.kt / OnlineKogo.kt から辞書・規則リストを抽出し、
Swiftデータファイル (Kobun/TranslatorData.swift) を生成する。

手書き移植で語彙を落とさないための機械的変換。
使い方:
    python3 tools/generate_swift_data.py [Androidソースのディレクトリ]
既定のAndroidソース: ~/workspace/kobun-app/KobunHonyaku/app/src/main/java/com/useless/kobun
"""
import re
import sys
from pathlib import Path

PAIR_LISTS = [
    "phrases", "nouns", "verbs", "adverbs", "adjectives", "adjectiveStems",
    "katakanaWords", "modernWords", "classicalWords", "styleReverseWords",
]
REGEX_LISTS = [
    "colloquialRules", "specialVerbRules", "auxiliaryRules",
    "conjugationRules", "kanaRules", "toModernRules",
]
# applyStyle 内の文体別リスト (KobunStyle.X -> listOf(...))
STYLE_LISTS = {
    "styleSamurai": "SAMURAI",
    "styleEdo": "EDO",
    "styleKanbun": "KANBUN",
}


def decode_kotlin_string(raw: str) -> str:
    """Kotlin文字列リテラルの中身(引用符なし)を実際の文字列に戻す。"""
    out = []
    i = 0
    while i < len(raw):
        c = raw[i]
        if c == "\\" and i + 1 < len(raw):
            n = raw[i + 1]
            if n == "u" and i + 5 < len(raw) + 1 and len(raw) >= i + 6:
                out.append(chr(int(raw[i + 2:i + 6], 16)))
                i += 6
                continue
            out.append({
                "n": "\n", "t": "\t", "r": "\r", "\\": "\\",
                '"': '"', "'": "'", "$": "$",
            }.get(n, n))
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def extract_list_body(source: str, marker: str) -> str:
    """marker の直後の listOf( ... ) の中身を、括弧の対応を見て取り出す。"""
    start = source.index(marker)
    open_paren = source.index("listOf(", start) + len("listOf(")
    depth = 1
    i = open_paren
    in_string = False
    while i < len(source) and depth > 0:
        c = source[i]
        if in_string:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_string = False
        else:
            if c == '"':
                in_string = True
            elif c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
        i += 1
    return source[open_paren:i - 1]


STRING = r'"((?:\\.|[^"\\])*)"'
PAIR_RE = re.compile(STRING + r"\s+to\s+" + STRING)
REGEX_PAIR_RE = re.compile(r"Regex\(" + STRING + r"\)\s+to\s+" + STRING)


def parse_pairs(body: str):
    return [(decode_kotlin_string(a), decode_kotlin_string(b))
            for a, b in PAIR_RE.findall(body)]


def parse_regex_pairs(body: str):
    return [(decode_kotlin_string(a), decode_kotlin_string(b))
            for a, b in REGEX_PAIR_RE.findall(body)]


def load_all(android_dir: Path):
    translator = (android_dir / "Translator.kt").read_text(encoding="utf-8")
    online = (android_dir / "OnlineKogo.kt").read_text(encoding="utf-8")
    data = {}
    for name in PAIR_LISTS:
        data[name] = parse_pairs(extract_list_body(translator, f"val {name}"))
    for name in REGEX_LISTS:
        data[name] = parse_regex_pairs(extract_list_body(translator, f"val {name}"))
    for swift_name, style in STYLE_LISTS.items():
        data[swift_name] = parse_pairs(
            extract_list_body(translator, f"KobunStyle.{style} ->"))
    data["headNouns"] = parse_pairs(extract_list_body(online, "val headNouns"))
    return data


def swift_escape(s: str) -> str:
    return (s.replace("\\", "\\\\")
             .replace('"', '\\"')
             .replace("\n", "\\n")
             .replace("\t", "\\t")
             .replace("\r", "\\r"))


def render_swift(data) -> str:
    lines = [
        "// このファイルは tools/generate_swift_data.py で Android版",
        "// Translator.kt / OnlineKogo.kt から機械的に生成した。手で編集しないこと。",
        "// 再生成: python3 tools/generate_swift_data.py",
        "",
        "enum TranslatorData {",
    ]
    order = PAIR_LISTS + list(STYLE_LISTS.keys()) + ["headNouns"] + REGEX_LISTS
    for name in order:
        pairs = data[name]
        lines.append(f"    // {name}: {len(pairs)}件")
        lines.append(f"    static let {name}: [(String, String)] = [")
        for a, b in pairs:
            lines.append(f'        ("{swift_escape(a)}", "{swift_escape(b)}"),')
        lines.append("    ]")
        lines.append("")
    lines.append("}")
    lines.append("")
    return "\n".join(lines)


def main():
    default = Path.home() / "workspace/kobun-app/KobunHonyaku/app/src/main/java/com/useless/kobun"
    android_dir = Path(sys.argv[1]).expanduser() if len(sys.argv) > 1 else default
    data = load_all(android_dir)
    out = Path(__file__).resolve().parent.parent / "Kobun" / "TranslatorData.swift"
    out.write_text(render_swift(data), encoding="utf-8")
    total = 0
    for name, pairs in data.items():
        print(f"{name}: {len(pairs)}")
        total += len(pairs)
    print(f"total: {total}")
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
