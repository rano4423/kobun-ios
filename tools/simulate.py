#!/usr/bin/env python3
"""抽出した辞書・規則データで変換エンジンをPython再現し、
Android版ユニットテスト(TranslatorTest.kt)と同じ期待値で検証する。

Swiftコンパイラが無い環境で、データ抽出とロジック移植の等価性を確かめるためのもの。
使い方: python3 tools/simulate.py [Androidソースのディレクトリ]
"""
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from generate_swift_data import load_all  # noqa: E402

DEFAULT_ANDROID = (
    Path.home()
    / "workspace/kobun-app/KobunHonyaku/app/src/main/java/com/useless/kobun"
)
TSV = Path(__file__).resolve().parent.parent / "Kobun" / "kogo_dict.tsv"

DATA = load_all(Path(sys.argv[1]).expanduser() if len(sys.argv) > 1 else DEFAULT_ANDROID)

TOKEN_HEAD = "\u2508\u2508"
TOKEN_TAIL = "\u2509\u2509"


def stable_sort_desc(pairs):
    return sorted(pairs, key=lambda p: -len(p[0]))


PROTECTED = stable_sort_desc(
    DATA["phrases"] + DATA["nouns"] + DATA["verbs"] + DATA["adverbs"]
    + DATA["adjectives"] + DATA["katakanaWords"] + DATA["modernWords"]
)

BUNDLED = []
for line in TSV.read_text(encoding="utf-8").splitlines():
    parts = line.split("\t")
    if len(parts) == 2 and parts[0].strip() and parts[1].strip():
        BUNDLED.append((parts[0], parts[1]))


def rebuild_combined():
    items = [(p, 0) for p in PROTECTED] + [(p, 1) for p in BUNDLED]
    items.sort(key=lambda x: (-len(x[0][0]), x[1]))
    seen, out = set(), []
    for pair, _ in items:
        if pair[0] not in seen:
            seen.add(pair[0])
            out.append(pair)
    return out


COMBINED = rebuild_combined()
KNOWN_KEYS = [p[0] for p in COMBINED]


def apply_rules(text, rules):
    for pattern, template in rules:
        # Kotlin/Swiftの $1 形式を Python の \g<1> 形式へ
        py_template = re.sub(r"\$(\d+)", r"\\g<\1>", template)
        text = re.sub(pattern, py_template, text)
    return text


def katakana_to_hiragana(text):
    def conv(m):
        return "".join(
            chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in m.group(0))
    return re.sub(r"[ァ-ヴー]+", conv, text)


def intensify(text):
    openers = ["あはれ、", "いみじくも、", "げに、", "さても、"]
    index = 0
    out = []
    for sentence in text.split("。"):
        trimmed = sentence.strip()
        if len(trimmed) < 7 or any(trimmed.startswith(o) for o in openers):
            out.append(sentence)
        else:
            opener = openers[index % len(openers)]
            index += 1
            body = trimmed
            if trimmed.endswith(("なり", "けり", "侍り")):
                body = trimmed + "かな"
            out.append(opener + body)
    return "。".join(out)


def apply_style(text, style):
    if style == "heian" or not text.strip():
        return text
    rules = {
        "samurai": DATA["styleSamurai"],
        "edo": DATA["styleEdo"],
        "kanbun": DATA["styleKanbun"],
    }[style]
    for a, b in rules:
        text = text.replace(a, b)
    return text


def to_kobun(input_text, online=(), style="heian", intensity=1):
    if not input_text.strip():
        return ""
    vault = []
    text = apply_rules(input_text, DATA["colloquialRules"])
    for a, b in list(online) + COMBINED:
        if a not in text:
            continue
        vault.append(b)
        text = text.replace(a, f"{TOKEN_HEAD}{len(vault) - 1}{TOKEN_TAIL}")
    for a, b in DATA["adjectiveStems"]:
        text = text.replace(a, b)
    text = apply_rules(text, DATA["specialVerbRules"])
    text = apply_rules(text, DATA["auxiliaryRules"])
    if intensity >= 1:
        text = apply_rules(text, DATA["conjugationRules"])
        text = apply_rules(text, DATA["kanaRules"])
        text = katakana_to_hiragana(text)
    result = re.sub(
        re.escape(TOKEN_HEAD) + r"(\d+)" + re.escape(TOKEN_TAIL),
        lambda m: vault[int(m.group(1))], text)
    if intensity >= 2:
        result = intensify(result)
    return apply_style(result, style)


def to_modern_curated():
    style = [(a, b) for a, b in DATA["styleReverseWords"] if a != b]
    classical = [
        (a, b) for a, b in DATA["classicalWords"]
        if a != b and (len(a) >= 2 or "一" <= a[0] <= "龠")
    ]
    aux = {"べし", "まほし", "なり", "けり", "ざりき", "ざる",
           "たり", "侍り", "候ふ", "たまへ", "たまふ"}
    reversed_pairs = [
        (b, a) for a, b in PROTECTED
        if len(b) >= 2 and b != a and b not in aux
    ]
    seen, out = set(), []
    for pair in style + classical + reversed_pairs:
        if pair[0] not in seen:
            seen.add(pair[0])
            out.append(pair)
    return stable_sort_desc(out)


TO_MODERN_CURATED = to_modern_curated()


def to_modern(input_text):
    if not input_text.strip():
        return ""
    vault = []
    text = input_text
    seen, bundled_reverse = set(), []
    for modern, archaic in BUNDLED:
        pair = (archaic, modern)
        if len(archaic) >= 3 and 1 <= len(modern) <= 8 and archaic != modern \
                and archaic not in seen:
            seen.add(archaic)
            bundled_reverse.append(pair)
    bundled_reverse = stable_sort_desc(bundled_reverse)
    for a, b in TO_MODERN_CURATED + bundled_reverse:
        if a not in text:
            continue
        vault.append(b)
        text = text.replace(a, f"{TOKEN_HEAD}{len(vault) - 1}{TOKEN_TAIL}")
    text = apply_rules(text, DATA["toModernRules"])
    result = re.sub(
        re.escape(TOKEN_HEAD) + r"(\d+)" + re.escape(TOKEN_TAIL),
        lambda m: vault[int(m.group(1))], text)
    return result.replace("だだ。", "だ。").replace("であるだ。", "である。")


def java_hash_code(s):
    h = 0
    for ch in s:
        h = (h * 31 + ord(ch)) & 0xFFFFFFFF
    return h - 0x100000000 if h >= 0x80000000 else h


def core_of(gloss):
    s = gloss.strip()
    for suffix in ["の一種", "のひとつ", "の一つ", "である", "です", "のこと",
                   "こと", "をいう", "を言う", "というもの", "といふもの", "もの"]:
        if s.endswith(suffix) and len(s) > len(suffix) + 1:
            s = s[:-len(suffix)]
            break
    if "であり" in s:
        head = s.split("であり")[0].strip()
        if 3 <= len(head) <= 20:
            s = head
    if len(s) > 14 and "、" in s:
        segments = [x.strip() for x in s.split("、") if len(x.strip()) >= 3]
        with_head = [x for x in segments
                     if any(x.endswith(h) for h, _ in DATA["headNouns"])]
        picked = with_head[-1] if with_head else (segments[-1] if segments else None)
        if picked and len(picked) < len(s):
            s = picked
    if len(s) > 14:
        for marker in ["させる", "される", "における", "のための", "によって",
                       "により", "を用いて", "を使って", "した", "する"]:
            idx = s.rfind(marker)
            if idx < 0:
                continue
            tail = s[idx + len(marker):].strip()
            if 3 <= len(tail) <= 14:
                s = tail
                break
            if 1 <= len(tail) <= 2:
                tail = s[max(0, idx - 8):].strip()
                if 4 <= len(tail) <= 16:
                    s = tail
                    break
    s = s.strip()
    for prefix in ["または", "また、", "また"]:
        if s.startswith(prefix):
            s = s[len(prefix):]
            break
    s = s.strip("、，・をにはがと 　")
    return s or gloss


def templates_for(word, gloss, core, head_replaced):
    text = gloss + word

    def has(*keys):
        return any(k in text for k in keys)

    if len(core) > 8:
        return [core, f"南蛮の{core}", f"大いなる{core}"]
    if has("航空", "飛行", "空を飛", "ドローン"):
        return [f"空を翔ける{core}", f"天翔ける{core}", core]
    if has("機械", "装置", "設備", "器具", "機器", "コンピュータ",
           "電子", "アプリ", "ソフトウェア", "システム"):
        return ([core, f"南蛮渡りの{core}", f"大いなる{core}"] if head_replaced
                else [f"{core}のからくり", f"からくりの{core}", f"南蛮渡りの{core}"])
    if has("制度", "仕組み", "仕組", "契約", "定額", "料金",
           "サービス", "方法", "方式", "規則"):
        return ([core, f"世の習ひなる{core}", f"南蛮の{core}", f"大いなる{core}"]
                if head_replaced
                else [f"{core}の契り", f"{core}の掟", core])
    if has("料理", "食品", "食べ物", "飲み物", "菓子", "酒", "麺", "飯"):
        return ([core, f"南蛮の{core}", f"大いなる{core}"] if head_replaced
                else [f"{core}の馳走", f"南蛮の{core}", core])
    if has("職業", "人である", "者である", "選手", "歌手", "作家", "俳優"):
        return [f"{core}師", f"{core}の者", core]
    if has("施設", "建物", "場所", "店舗", "店である", "駅", "学校", "病院"):
        return ([core, f"人の集まる{core}", f"南蛮の{core}"] if head_replaced
                else [f"{core}の処", f"{core}屋敷", core])
    if has("動物", "鳥", "魚", "植物", "花", "木である"):
        return [f"{core}もどき", f"山の{core}", core]
    if has("考え", "概念", "気持ち", "感情", "思想", "理論", "状態"):
        return ([core, f"深き{core}", f"大いなる{core}"] if head_replaced
                else [f"{core}の心", f"{core}の思ひ", core])
    return [core, f"南蛮の{core}", f"大いなる{core}"]


def coin_name(word, gloss, variant=0):
    core = core_of(gloss)
    replaced = False
    for head, archaic in DATA["headNouns"]:
        if core.endswith(head) and len(core) > len(head):
            core = core[:-len(head)] + archaic
            replaced = True
            break
    kobun_core = to_kobun(core).rstrip("。、")
    for suffix in ["なり", "である", "です"]:
        if kobun_core.endswith(suffix):
            kobun_core = kobun_core[:-len(suffix)]
    if not kobun_core.strip():
        kobun_core = core
    templates = templates_for(word, gloss, kobun_core, replaced)
    seed = abs(java_hash_code(word) + variant * 31)
    return templates[seed % len(templates)]


JUNK = re.compile(
    "借用語|も参照|略語|由来|音写|表記は|説が有力|俗説|発音|IPA|語源|同義語|類義語|対義語|関連語|翻訳|熟語")


def trim_edges(text):
    return text.strip("、，・はがと 　")


def shorten_to_gloss(word, text):
    s = text
    for _ in range(3):
        s = re.sub(r"[（(][^（()]*[）)]", " ", s)
    s = s.split("（")[0].split("(")[0].split("。")[0]
    if "とは" in s:
        s = s.split("とは", 1)[1]
    if "は、" in s:
        s = s.split("は、", 1)[1]
    s = trim_edges(s.strip()[len(word):] if s.strip().startswith(word) else s.strip())
    for suffix in ["である", "です", "のこと", "こと", "をいう", "を言う"]:
        if s.endswith(suffix):
            s = s[:-len(suffix)]
            break
    s = trim_edges(s)
    if len(s) < 2 or s == word or JUNK.search(s):
        return None
    return s


def parse_wiktionary(word, extract):
    candidates, section = [], ""
    for raw in extract.splitlines():
        line = raw.strip()
        if line.startswith("="):
            section = line.strip("= ")
            continue
        if not line or section != "名詞":
            continue
        if line == word or line.startswith(word + "【") or line.startswith(word + " "):
            continue
        if line.startswith("（") and "派生" in line:
            continue
        sentence = line.split("。")[0].strip()
        sentence = re.sub(r"^\([^)]*\)\s*", "", sentence)
        sentence = re.sub(r"^（[^）]*）\s*", "", sentence)
        if 3 <= len(sentence) <= 60 and not JUNK.search(sentence):
            candidates.append(sentence)
    if not candidates:
        return None

    def score(s):
        point = 0
        if any(s.endswith(h) for h, _ in DATA["headNouns"]):
            point += 4
        if 5 <= len(s) <= 30:
            point += 2
        if "また" in s:
            point -= 2
        if "こと" in s:
            point -= 1
        return point

    best = max(candidates, key=lambda s: (score(s), -len(s)))
    return shorten_to_gloss(word, best)


def check(label, condition, detail=""):
    status = "OK " if condition else "FAIL"
    print(f"[{status}] {label} {detail}")
    return bool(condition)


def main():
    results = []
    print(f"bundled tsv: {len(BUNDLED)}件")
    results.append(check("tsv 2524件", len(BUNDLED) == 2524))

    cases = [
        ("こんにちは。私は学生です。", "いかに、御機嫌麗しゅう。われは学生なり。"),
        ("ここで走ってはいけない。", "ここで走るべからず。"),
        ("彼は鬼のようだ。", "かの男は鬼のごとし。"),
    ]
    for src, expected in cases:
        got = to_kobun(src)
        results.append(check(f"toKobun {src}", got == expected, f"-> {got}"))

    out = to_kobun("スマホで動画を見て、推しの配信にコメントした。")
    results.append(check("現代語彙", "文遣りの鏡" in out and "動く絵" in out
                         and "スマホ" not in out and "コメント" not in out, f"-> {out}"))

    samurai = to_kobun("私は学生です。", style="samurai")
    edo = to_kobun("私は学生です。", style="edo")
    kanbun = to_kobun("私は学生です。", style="kanbun")
    results.append(check("文体 武士", "拙者" in samurai and "でござる" in samurai, f"-> {samurai}"))
    results.append(check("文体 江戸", "あっし" in edo, f"-> {edo}"))
    results.append(check("文体 漢文", "吾" in kanbun and "也" in kanbun, f"-> {kanbun}"))

    light = to_kobun("私は学生です。明日も学校へ行きます。", intensity=0)
    strong = to_kobun("私は学生です。明日も学校へ行きます。", intensity=2)
    results.append(check("濃さ", light != strong
                         and any(x in strong for x in ["あはれ", "いみじくも", "げに", "さても"]),
                         f"-> {strong}"))

    for word, gloss in [
        ("サブスクリプション", "定額制のサービス"),
        ("ドローン", "無人航空機"),
        ("人工知能", "コンピュータによる知能の模倣"),
        ("プリン", "卵と牛乳で作る菓子"),
        ("未知の語", "何らかの概念"),
    ]:
        names = [coin_name(word, gloss, v) for v in range(8)]
        results.append(check(
            f"名付け {word}",
            all(n and "といふもの" not in n and "というもの" not in n for n in names),
            f"-> {names[0]}"))
    names = {coin_name("サブスクリプション", "定額制のサービス", v) for v in range(8)}
    results.append(check("引き直し", len(names) >= 3, f"-> {sorted(names)}"))

    extract = """どろん も参照。


== 日本語 ==


=== 語源 ===
英語 drone からの借用語


=== 名詞 ===
ドローン

低く単調な音。また、そのような音でうたったり演奏したりすること。
遠隔制御により飛行する無人の機械。"""
    gloss = parse_wiktionary("ドローン", extract)
    results.append(check("Wiktionary語釈", gloss == "遠隔制御により飛行する無人の機械",
                         f"-> {gloss}"))
    coined = coin_name("ドローン", gloss)
    results.append(check("ドローン名付け", coined.endswith("からくり")
                         and "借用語" not in coined and "参照" not in coined,
                         f"-> {coined}"))

    sub = coin_name("サブスクリプション", "定額制のコンテンツやサービス")
    results.append(check("サブスク名付け", "契り" in sub and "サービスの契り" not in sub,
                         f"-> {sub}"))
    coffee = coin_name(
        "コーヒー",
        "アカネ科の植物・コーヒーノキの種子を焙煎したのち、湯などで成分を抽出した飲み物")
    results.append(check("コーヒー名付け", coffee.endswith("飲み物")
                         and "といふもの" not in coffee and "とやら" not in coffee
                         and "殿" not in coffee, f"-> {coffee}"))

    taketori = to_modern("今は昔、竹取の翁といふものありけり。")
    results.append(check("竹取物語", "おじいさん" in taketori and "いた" in taketori
                         and "ありけり" not in taketori, f"-> {taketori}"))
    makura = to_modern(
        "春はあけぼの。やうやう白くなりゆく山際、少し明かりて、紫だちたる雲の細くたなびきたる。")
    results.append(check("枕草子", "明け方" in makura and "だんだん" in makura
                         and "なっていく" in makura, f"-> {makura}"))
    hojoki = to_modern("ゆく河の流れは絶えずして、しかももとの水にあらず。")
    results.append(check("方丈記", "ではない" in hojoki and "あらず" not in hojoki,
                         f"-> {hojoki}"))
    for src, needle in [
        ("花咲きけり。", "咲いた"), ("雨降らざりき。", "降らなかった"),
        ("見まほし。", "見たい"), ("行くべし。", "べきだ"),
    ]:
        got = to_modern(src)
        results.append(check(f"助動詞 {src}", needle in got, f"-> {got}"))
    okashi = to_modern("いとをかし。")
    results.append(check("いとをかし", "とても" in okashi and "趣がある" in okashi,
                         f"-> {okashi}"))
    modern = to_modern("われは学生なり。")
    results.append(check("逆翻訳基本", "学生" in modern and "なり" not in modern,
                         f"-> {modern}"))

    back = to_modern(to_kobun("私は学生です。"))
    results.append(check("往復", "学生" in back and "私" in back, f"-> {back}"))
    back_samurai = to_modern(samurai)
    results.append(check("武士往復", "私" in back_samurai and "学生" in back_samurai
                         and "拙者" not in back_samurai and "ござる" not in back_samurai,
                         f"-> {back_samurai}"))

    print(f"\n{sum(results)}/{len(results)} passed")
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
