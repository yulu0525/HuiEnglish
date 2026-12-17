# -*- coding: utf-8 -*-
"""为四六级词库 cet.json 批量补例句（Tatoeba 为主，TED 演讲字幕为辅）。

数据来源（均需署名，详见 README「第三方数据与许可」）：
    1. Tatoeba 中英句对（CC-BY 2.0 FR）
       https://downloads.tatoeba.org/exports/per_language/eng/eng_sentences.tsv.bz2
       https://downloads.tatoeba.org/exports/per_language/cmn/cmn_sentences.tsv.bz2
       https://downloads.tatoeba.org/exports/per_language/eng/eng-cmn_links.tsv.bz2
    2. TED2013 中英句对（OPUS，TED 演讲字幕，CC BY-NC-ND 4.0，仅用于非商用/个人学习；
       若后续要商用，请加 --no-ted 只用 Tatoeba）
       https://object.pouta.csc.fi/OPUS-TED2013/v1.1/moses/en-zh.txt.zip

依赖：
    pip install opencc-python-reimplemented
    ECDICT 的 ecdict.csv（MIT）用于取单词的屈折变化形式（复数/过去式/进行时等）。

用法：
    python tools/build_cet_examples.py \
        --tatoeba-dir tools/sources/tatoeba \
        --ted-dir tools/sources/ted2013 \
        --ecdict tools/ecdict.csv
    选项：
        --cet PATH        待补全的 cet.json（默认客户端 rawfile/cet.json）
        --no-ted          只使用 Tatoeba
        --rewrite         清空后重算（默认会保留已有非空 example，便于增量）

筛选/打分规则：
    - 英文：4~20 词、12~120 字符、首字母大写、以 . ! ? 结尾、只允许常见 ASCII 标点、
      不含脏话；优先原形命中（而非屈折形式）、优先少专有名词、优先 6~12 词的短句。
    - 中文：经 OpenCC 繁转简；必须含中文且以标点收尾；过滤粤语用字和夹带英文的译文。
    - 每个词只取评分最优的一条，结果带 exampleSource（tatoeba / ted2013 / ted2020）。
"""
import argparse
import bz2
import collections
import csv
import json
import re
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CET = ROOT / "huienglish-client" / "entry" / "src" / "main" / "resources" / "rawfile" / "cet.json"
DEFAULT_ECDICT = ROOT / "tools" / "ecdict.csv"

TOKEN_RE = re.compile(r"[A-Za-z]+(?:'[A-Za-z]+)?")
ASCII_OK_RE = re.compile(r"^[A-Za-z0-9 ,.'\"!?;:()\-]+$")
CJK_RE = re.compile(r"[\u4e00-\u9fff]")
CANTONESE_CHARS = set("嘅咗喺唔係佢乜啲嗰咁冇睇畀哋揾攞啱噃喇囉咩咪")
BAD_WORDS = {
    "fuck", "fucking", "fucked", "shit", "bitch", "whore", "nigger", "porn",
    "rape", "raped", "bastard", "slut", "dick", "cock", "pussy", "asshole",
}
VOWELS = set("aeiou")
START_CONJ = ("and ", "but ", "so ", "well ", "now ", "because ", "or ", "also ", "then ", "that's why ")

try:
    from opencc import OpenCC

    _CC = OpenCC("t2s")
except Exception:  # pragma: no cover - 环境未装 opencc 时退化为不转换
    _CC = None


def to_simplified(text: str) -> str:
    return _CC.convert(text) if _CC is not None else text


def norm_zh(raw: str) -> str:
    text = (raw or "").strip().replace("\u3000", " ")
    text = to_simplified(text)
    # 去掉中文标点两侧多余空格
    text = re.sub(r"\s+([，。！？；：、）】》])", r"\1", text)
    text = re.sub(r"([（【《])\s+", r"\1", text)
    text = re.sub(r"[，,、；;]\s*([。！？])", r"\1", text)
    text = re.sub(r"\s+", " ", text).strip()
    if text and text[-1] not in "。！？…!?":
        text += "。"
    return text


def clean_zh(raw: str, max_len: int) -> str:
    if not raw:
        return ""
    src = raw.strip().replace("\u3000", " ")
    if len(src) < 3 or len(src) > max_len + 8:
        return ""
    if re.search(r"[A-Za-z]{2,}", src):
        return ""
    if "http" in src or "www." in src:
        return ""
    if "……" in src or "..." in src:
        return ""
    if any(ch in CANTONESE_CHARS for ch in src):
        return ""
    converted = to_simplified(src)
    if len(CJK_RE.findall(converted)) < max(2, len(converted) * 0.45):
        return ""
    out = norm_zh(src)
    if len(out) < 3 or len(out) > max_len:
        return ""
    return out


def clean_en(raw: str) -> str:
    return re.sub(r"\s+", " ", (raw or "").strip())


def generate_forms(word: str, ecdict_exchange: str) -> set:
    """返回单词本身 + ECDICT exchange 里的屈折形式 + 规则推导的常见变形。"""
    forms = {word}
    for part in (ecdict_exchange or "").split("/"):
        if ":" in part:
            key, val = part.split(":", 1)
            if key in ("p", "d", "i", "3", "s", "r", "t") and val.strip():
                forms.add(val.strip().lower())
    # 规则变形（部分不规则词 ECDICT 缺失时兜底）
    w = word
    forms |= {w + "s", w + "es", w + "ed", w + "d", w + "ing"}
    if w.endswith("e"):
        forms |= {w[:-1] + "ing", w[:-1] + "ed"}
    if w.endswith("y") and len(w) > 2 and w[-2] not in VOWELS:
        forms |= {w[:-1] + "ies", w[:-1] + "ied"}
    if len(w) > 2 and w[-1] not in "aeiouwxy" and w[-2] in VOWELS and w[-3] not in VOWELS:
        forms |= {w + w[-1] + "ed", w + w[-1] + "ing"}
    return {f for f in forms if f and f.isalpha()}


def us_spelling_variants(word: str) -> set:
    """英式拼写 -> 常见美式拼写，便于用美式语料匹配（defence/defense 等）。"""
    out = set()
    if "our" in word:
        out.add(word.replace("our", "or"))
    if "isation" in word:
        out.add(word.replace("isation", "ization"))
    if "ise" in word:
        out.add(word.replace("ise", "ize"))
    if "yse" in word:
        out.add(word.replace("yse", "yze"))
    if "ogue" in word:
        out.add(word.replace("ogue", "og"))
    if word.endswith("ce"):
        out.add(word[:-2] + "se")
    if word.endswith("re"):
        out.add(word[:-2] + "er")
    if "ll" in word:
        out.add(word.replace("ll", "l"))
    out.discard(word)
    return out


def score_pair(word: str, forms: set, text: str, zh_raw: str, source: str):
    """对候选例句打分，越接近 0 越好；不满足硬性条件返回 None。"""
    toks = TOKEN_RE.findall(text)
    if not toks:
        return None
    low = [t.lower() for t in toks]
    exact = word in low
    if not exact and not (set(low) & forms):
        return None
    wc = len(toks)
    if wc < 4 or wc > 20:
        return None
    if len(text) < 12 or len(text) > 120:
        return None
    if not ASCII_OK_RE.match(text):
        return None
    if not text[0].isupper():
        return None
    if not text.endswith((".", "!", "?")):
        return None
    if "..." in text or ".." in text:
        return None
    if set(low) & BAD_WORDS:
        return None
    zh = clean_zh(zh_raw, 68)
    if not zh:
        return None

    proper = 0
    for i, t in enumerate(toks):
        if i > 0 and t[0].isupper() and t not in ("I", "I'm", "I've", "I'll", "I'd"):
            proper += 1
    s = 0.0
    if not exact:
        s += 3.5
    s += min(proper, 4) * 1.3
    s += abs(wc - 8) * 0.45
    if len(text) > 85:
        s += (len(text) - 85) * 0.05
    if re.search(r"\d", text):
        s += 1.2
    if '"' in text:
        s += 1.5
    if "--" in text or " - " in text:
        s += 1.2
    if to_simplified(zh_raw.strip()) != zh_raw.strip():
        s += 0.6  # 繁体原文轻微降权（转换后可能有个别词不地道）
    if source != "tatoeba":
        s += 0.4
        if low[0] + " " in START_CONJ or text.startswith("("):
            s += 1.5
    s += abs(len(zh) - 16) * 0.03
    return s, zh


def load_forms(cet_words, ecdict_path: Path, ecdict_exchange: dict) -> dict:
    forms_map = {}
    for w in cet_words:
        forms_map[w] = generate_forms(w, ecdict_exchange.get(w, ""))
    return forms_map


def read_exchange(ecdict_path: Path, cet_words: set) -> dict:
    """只保留 CET 词的 exchange 字段，避免常驻 77 万行数据。"""
    out = {}
    with ecdict_path.open("r", encoding="utf-8", errors="ignore", newline="") as f:
        for row in csv.DictReader(f):
            w = (row.get("word") or "").strip()
            if w in cet_words:
                out[w] = row.get("exchange") or ""
    return out


def build_tatoeba(tatoeba_dir: Path, forms_map: dict, wanted: set):
    """读 Tatoeba 三个文件，返回 {word: (en, zh)} 的候选列表。"""
    eng_links = collections.defaultdict(list)
    with bz2.open(tatoeba_dir / "eng-cmn_links.tsv.bz2", "rt", encoding="utf-8") as f:
        for line in f:
            p = line.rstrip("\n").split("\t")
            if len(p) >= 2:
                eng_links[p[0]].append(p[1])
    want_eng = set(eng_links)
    want_cmn = {c for v in eng_links.values() for c in v}
    cmn = {}
    with bz2.open(tatoeba_dir / "cmn_sentences.tsv.bz2", "rt", encoding="utf-8") as f:
        for line in f:
            p = line.rstrip("\n").split("\t")
            if len(p) >= 3 and p[0] in want_cmn:
                cmn[p[0]] = p[2]
    linked = {}
    with bz2.open(tatoeba_dir / "eng_sentences.tsv.bz2", "rt", encoding="utf-8") as f:
        for line in f:
            p = line.rstrip("\n").split("\t")
            if len(p) >= 3 and p[0] in want_eng:
                linked[p[0]] = clean_en(p[2])

    # 先建立 token -> 句子集合 的倒排索引，再按每个词的屈折/拼写变体聚合候选句
    token_sents = collections.defaultdict(set)
    for sid, text in linked.items():
        for tk in set(TOKEN_RE.findall(text.lower())):
            token_sents[tk].add(sid)

    result = {}
    for w in wanted:
        match_forms = forms_map[w] | us_spelling_variants(w)
        sids = set()
        for f in match_forms:
            sids |= token_sents.get(f, set())
        best = None
        for sid in sids:
            text = linked[sid]
            for zid in eng_links[sid]:
                zh_raw = cmn.get(zid)
                if not zh_raw:
                    continue
                r = score_pair(w, match_forms, text, zh_raw, "tatoeba")
                if r is None:
                    continue
                sc, zh = r
                key = (round(sc, 4), int(sid))
                if best is None or key < best[0]:
                    best = (key, text, zh, "tatoeba")
        if best is not None:
            result[w] = (best[1], best[2], best[3])
    return result


def build_ted(ted_dir: Path, forms_map: dict, wanted: set):
    """读 OPUS TED 字幕句对（TED2013 / TED2020 等），给 Tatoeba 未覆盖的词补例句。"""
    result = {}
    form2 = collections.defaultdict(set)
    for w in wanted:
        for f in forms_map[w] | us_spelling_variants(w):
            form2[f].add(w)
    for en_file in sorted(ted_dir.glob("*.en")):
        zh_file = en_file.with_suffix(".zh")
        if not zh_file.exists():
            continue
        source = en_file.name.split(".")[0].lower()
        ens = en_file.read_text(encoding="utf-8", errors="ignore").splitlines()
        zhs = zh_file.read_text(encoding="utf-8", errors="ignore").splitlines()
        index = collections.defaultdict(set)
        for i, e in enumerate(ens):
            for tk in set(TOKEN_RE.findall(e.lower())):
                for w in form2.get(tk, ()):
                    index[w].add(i)
        for w in wanted:
            if w in result:
                continue
            match_forms = forms_map[w] | us_spelling_variants(w)
            best = None
            for i in index.get(w, ()):
                text = clean_en(ens[i])
                zh_raw = zhs[i] if i < len(zhs) else ""
                r = score_pair(w, match_forms, text, zh_raw, source)
                if r is None:
                    continue
                sc, zh = r
                key = (round(sc, 4), i)
                if best is None or key < best[0]:
                    best = (key, text, zh, source)
            if best is not None:
                result[w] = (best[1], best[2], best[3])
    return result


def main() -> int:
    ap = argparse.ArgumentParser(description="为 cet.json 批量补例句")
    ap.add_argument("--cet", default=str(DEFAULT_CET))
    ap.add_argument("--ecdict", default=str(DEFAULT_ECDICT))
    ap.add_argument("--tatoeba-dir", required=True, help="含 Tatoeba 三个 tsv.bz2 的目录")
    ap.add_argument("--ted-dir", default="", help="含 TED*.en / TED*.zh 的目录（可选）")
    ap.add_argument("--no-ted", action="store_true")
    ap.add_argument("--rewrite", action="store_true", help="已有例句也重新选取")
    args = ap.parse_args()

    cet_path = Path(args.cet)
    cet = json.loads(cet_path.read_text(encoding="utf-8"))
    words = [x["spelling"] for x in cet]
    t0 = time.time()
    print(f"[1/3] 读取 ECDICT exchange：{args.ecdict}")
    exchange = read_exchange(Path(args.ecdict), set(words))
    forms_map = load_forms(words, Path(args.ecdict), exchange)
    print(f"      完成，{len(forms_map)} 词，用时 {time.time() - t0:.1f}s")

    existing = {x["spelling"]: x.get("example") for x in cet} if not args.rewrite else {}
    need = {w for w in words if not existing.get(w)}

    print(f"[2/3] Tatoeba 中英句对筛选（待补 {len(need)} 词）")
    got = build_tatoeba(Path(args.tatoeba_dir), forms_map, need)
    print(f"      Tatoeba 命中 {len(got)} 词，用时 {time.time() - t0:.1f}s")

    if args.ted_dir and not args.no_ted:
        left = need - set(got)
        print(f"[3/3] TED 字幕句对补漏（剩余 {len(left)} 词）")
        if left:
            got.update(build_ted(Path(args.ted_dir), forms_map, left))
        print(f"      累计命中 {len(got)} 词，用时 {time.time() - t0:.1f}s")
    else:
        print("[3/3] 跳过 TED 补漏")

    stat = collections.Counter()
    for item in cet:
        w = item["spelling"]
        if w in got:
            en, zh, src = got[w]
            item["example"] = en
            item["exampleZh"] = zh
            item["exampleSource"] = src
            stat[src] += 1
        elif args.rewrite or not item.get("example"):
            item["example"] = ""
            item["exampleZh"] = ""
            item["exampleSource"] = ""
        else:
            stat[item.get("exampleSource") or "existing"] += 1

    cet_path.write_text(json.dumps(cet, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    filled = sum(1 for x in cet if x.get("example"))
    print(f"\n完成：{filled}/{len(cet)} 词带例句（{filled * 100.0 / len(cet):.1f}%），来源统计：{dict(stat)}")
    empty = [x["spelling"] for x in cet if not x.get("example")]
    print(f"仍缺例句 {len(empty)} 词：{', '.join(empty[:40])}{' ...' if len(empty) > 40 else ''}")
    print(f"写入：{cet_path}（{cet_path.stat().st_size / 1024:.0f} KB）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
