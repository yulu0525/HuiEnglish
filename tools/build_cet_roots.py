# -*- coding: utf-8 -*-
"""用 engra 词根词缀库（MIT）批量补全 cet.json 的词根与助记，并扩充 roots.json。

数据来源：
    https://github.com/eslsoft/engra （MIT License，Copyright © 2023 Ambor）
    需要把仓库解压到 tools/engra（脚本读取其中的 dict/roots/*.yml 与 dict/words.csv）。

处理内容：
    1. 只采用 engra 中**带中文释义**的词根文件（约 290 个），避免把纯词干/词族当成词根；
    2. 把四六级词映射到词根：
       - 优先采用「词根字母出现在单词里 / 词根树里带助记」的候选；
       - 复用手写 roots.json 里已有同根词条（tain/vis/spect/port 等 15 条的 id 1~15）；
       - 修正 engra 社区数据中的明显错释义（如 gram 写成“克”、fact 写成“事实”）；
       - 剔除明显误挂的词（如 surplus→cracy、absence→sent 等）。
    3. 新词根追加进 roots.json，id 从 101 起；每条带 rootText、meaningZh、storyZh、rootWordIds；
    4. 给 cet.json 每个词写 rootId（无可靠词根则为 0）与 mnemonic（engra 逐词助记，已清洗）。

用法：
    python tools/build_cet_roots.py --engra-dir tools/engra
    可选：--cet PATH  --roots PATH
"""
import argparse
import csv
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

try:
    import yaml
except ImportError:  # pragma: no cover
    print("缺少 PyYAML，请先执行：pip install pyyaml")
    raise SystemExit(1)

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CET = ROOT / "huienglish-client" / "entry" / "src" / "main" / "resources" / "rawfile" / "cet.json"
DEFAULT_ROOTS = ROOT / "huienglish-client" / "entry" / "src" / "main" / "resources" / "rawfile" / "roots.json"
DEFAULT_ENGRA = ROOT / "tools" / "engra"
NEW_ROOT_ID_START = 101

# 已有手写词根（roots.json id 1~15）的复用关系：engra 根 key -> 已有 id
REUSE_EXISTING = {
    "tain": 1, "ten": 1,
    "vis": 2, "vid": 2,
    "dict": 3, "scrib": 3,
    "frag": 4, "fract": 4,
    "port": 5,
    "spect": 6,
    "tract": 7,
    "struct": 8,
    "cycl": 9,
    "bene": 11,
    "ject": 12,
    "cid-1": 13,
    "duc": 14, "duct": 14,
    "clud": 15, "clus": 15,
}

# 同一个词根的拼写变体文件（engra 拆成了多个 yml）合并到一个根
KEY_ALIAS = {
    "tent": "tend",
    "tens": "tend",
    "tin": "tain",
    "cours": "cur-2",
    "volv": "volu",
}

# 修正 engra 社区数据里的明显错误释义（按归一化后的根 key）
MEANING_FIX = {
    "gram": "写，画，文字",
    "fact": "做，作",
    "sent": "感觉，感知",
    "cour": "心",
    "par": "准备；生，产",
    "leg": "法；读；委派",
    "val": "强；价值",
    "claim": "喊叫，叫喊",
    "tend": "伸，拉",
    "mini": "小",
    "rid": "笑",
    "rod": "咬，啮",
    "tail": "切，割",
    "van": "空，无",
    "tin": "握，持，守",
    "tort": "扭",
    "found": "基础，底",
    "crat": "统治；…的拥护者",
}

# 明显不属于该词根的词（engra 误挂或同形词），命中则不给词根
EXCLUDE_PAIRS = {
    ("sent", "absence"), ("sent", "absent"), ("sent", "presentation"), ("sent", "presently"),
    ("sent", "represent"), ("sent", "representation"), ("sent", "representative"),
    ("gram", "kilogram"),
    ("tain", "tin"),
    ("rid", "rid"),
    ("rod", "rod"),
    ("tail", "tail"),
    ("van", "van"),
    ("cracy", "surplus"),
    ("fund", "found"), ("fund", "foundation"),
    ("later", "later"),
    ("tag", "tag"),
    ("tour", "tour"),
    ("arch-1", "arch"), ("arch-2", "arch"),
    ("fund", "profound"),
}

CJK_RE = re.compile(r"[\u4e00-\u9fff]")


def s(v) -> str:
    return v.strip() if isinstance(v, str) else ""


def load_engra(engra_dir: Path):
    dict_dir = engra_dir / "dict" if (engra_dir / "dict").is_dir() else engra_dir
    roots_dir = dict_dir / "roots"
    words_csv = dict_dir / "words.csv"
    if not roots_dir.is_dir() or not words_csv.exists():
        raise SystemExit(f"engra 目录不完整：{engra_dir}（需要 dict/roots 与 dict/words.csv）")
    roots = {}
    for p in sorted(roots_dir.glob("*.yml")):
        try:
            d = yaml.safe_load(p.read_text(encoding="utf-8"))
        except Exception:
            continue
        if isinstance(d, dict) and s(d.get("meaning")):
            roots[p.stem] = d
    rows = {}
    with words_csv.open("r", encoding="utf-8", newline="") as f:
        for r in csv.DictReader(f):
            name = s(r.get("name")).lower()
            if name:
                rows[name] = r
    return roots, rows


def base_key(k: str) -> str:
    return re.sub(r"-\d+$", "", k)


def canonical(k: str, roots: dict) -> str:
    k2 = KEY_ALIAS.get(k, k)
    return k2 if k2 in roots else k


def root_variants(k: str, roots: dict) -> set:
    """词根在单词中可能出现的拼写变体：根名、name 里的别名、释义里“也作 …”的变体。"""
    d = roots[k]
    out = {base_key(k).lower()}
    for tok in re.findall(r"[a-z]+", s(d.get("name")).lower()):
        out.add(tok)
    for m in re.finditer(r"也作([^）)]+)", s(d.get("meaning"))):
        for tok in re.findall(r"[a-z]+", m.group(1).lower()):
            out.add(tok)
    return {v for v in out if len(v) >= 2}


def clean_meaning(raw: str) -> str:
    text = re.sub(r"\s+", " ", s(raw)).strip()
    # 去掉中文释义前的英文解释（look看 -> 看）
    m = CJK_RE.search(text)
    if m and m.start() > 0:
        text = text[m.start():]
    # 变体说明统一： （lect也作leg，lig） -> （也作 leg、lig）
    def repl(mo):
        variants = mo.group(2).replace("，", "、").replace(",", "、").strip()
        return f"（也作 {variants}）"
    text = re.sub(r"（([A-Za-z\-]+)也作([^）]+)）", repl, text)
    text = text.replace("(", "（").replace(")", "）") if "(" in text and "（" not in text else text
    text = re.sub(r"\s+", " ", text).strip(" ，,；;、")
    return text


def clean_mnemonic(raw: str) -> str:
    text = re.sub(r"\s+", " ", s(raw)).strip()
    if not text or "见上" in text:
        return ""
    for _ in range(4):
        before = text
        text = re.sub(r"[；;，,、]?\s*[→=>]+\s*】$", "】", text)
        text = re.sub(r"[；;，,、]\s*】$", "】", text)
        text = re.sub(r"】\s*[→=>]+\s*$", "】", text)
        if text == before:
            break
    if not text or text.count("【") == 0:
        return ""
    return text


def walk_tree(node, key, has_mn, out):
    if not isinstance(node, dict):
        return
    mn = has_mn or bool(s(node.get("mnemonic")))
    name = s(node.get("name")).lower()
    if name:
        out[name].append((key, mn, s(node.get("mnemonic"))))
    children = node.get("children")
    if isinstance(children, list):
        for c in children:
            walk_tree(c, key, mn, out)


def display_root_text(key: str, roots: dict) -> str:
    name = s(roots[key].get("name"))
    toks = re.findall(r"[A-Za-z]+", name)
    if toks:
        return " / ".join(toks)
    return base_key(key)


def build(args) -> int:
    roots_data, rows = load_engra(Path(args.engra_dir))
    cet_path = Path(args.cet)
    roots_path = Path(args.roots)
    cet = json.loads(cet_path.read_text(encoding="utf-8"))
    existing_roots = json.loads(roots_path.read_text(encoding="utf-8"))
    # 只保留手写基础词根（id<101）；上一次脚本生成的新词根每次重建，保证可重复运行
    existing_roots = [r for r in existing_roots if r["id"] < NEW_ROOT_ID_START]
    existing_by_id = {r["id"]: r for r in existing_roots}
    cet_words = [x["spelling"] for x in cet]
    cet_word_set = set(cet_words)

    # 建 engra 词根树：单词 -> [(root_key, 有助记, 助记文本)]
    tree = defaultdict(list)
    for k, d in roots_data.items():
        walk_tree(d, k, False, tree)

    # 每个 CET 词的候选词根：words.csv 的 roots 字段 + 词根树归属
    def candidates(w: str):
        out = []
        r = rows.get(w)
        if r:
            rv = s(r.get("roots"))
            if rv:
                for token in re.split(r"[;,/]", rv):
                    token = token.strip().lower()
                    base = re.split(r"[-=]", token)[0].strip()
                    for cand in (token, base):
                        if not cand:
                            continue
                        if cand in roots_data:
                            out.append(canonical(cand, roots_data))
                            break
                        # 词根 key 带编号（cid-1 等）时尝试匹配 base
                        for k in roots_data:
                            if base_key(k) == base and k in (cand, base + "-1", base + "-2"):
                                out.append(canonical(k, roots_data))
                                break
        for k, mn, _ in tree.get(w, []):
            out.append(canonical(k, roots_data))
        # 去重（保序）
        seen = set()
        uniq = []
        for k in out:
            if k not in seen and k in roots_data:
                seen.add(k)
                uniq.append(k)
        return uniq

    word_root_key = {}
    word_mnemonic = {}
    skipped_excluded = 0
    for w in cet_words:
        cands = candidates(w)
        if not cands:
            continue
        scored = []
        for k in cands:
            vs = root_variants(k, roots_data)
            score = 0.0
            if any(v in w for v in vs):
                score += 3
            if any(kk == k and mn for kk, mn, _ in tree.get(w, [])):
                score += 2
            # words.csv 明确写过优先
            r = rows.get(w)
            if r and k in candidates_raw(w, rows, roots_data):
                score += 1
            score -= 0.1 * len(base_key(k))
            if base_key(k) == w and k not in REUSE_EXISTING:
                score -= 4  # 根名就是单词本身（如 brief/later/tag）通常只是词条释义，不是真词根
            scored.append((score, k))
        scored.sort(key=lambda t: (-t[0], t[1]))
        best = None
        for _, k in scored:
            if (k, w) in EXCLUDE_PAIRS:
                skipped_excluded += 1
                continue
            best = k
            break
        if best is None:
            continue
        word_root_key[w] = best
        # 助记：优先取该词根在词根树中的逐词助记，否则取任意带助记的
        mn_text = ""
        for k, mn, raw in tree.get(w, []):
            if canonical(k, roots_data) == best and mn:
                mn_text = clean_mnemonic(raw)
                if mn_text:
                    break
        if not mn_text:
            for k, mn, raw in tree.get(w, []):
                if mn:
                    mn_text = clean_mnemonic(raw)
                    if mn_text:
                        break
        if mn_text:
            word_mnemonic[w] = mn_text

    # 新词根 id、显示名
    new_roots = {}
    used_ids = set()
    used_texts = {r["rootText"] for r in existing_roots}
    assigned_keys = sorted(set(word_root_key.values()))
    for k in assigned_keys:
        reuse_id = None
        if k in REUSE_EXISTING and REUSE_EXISTING[k] in existing_by_id:
            reuse_id = REUSE_EXISTING[k]
        elif base_key(k) == "cid" and "切" in s(roots_data[k].get("meaning")):
            reuse_id = 13
        if reuse_id is not None:
            new_roots[k] = {"reuse": reuse_id}
            continue
        new_roots[k] = {"reuse": None}

    next_id = NEW_ROOT_ID_START
    for k in assigned_keys:
        info = new_roots[k]
        if info["reuse"] is not None:
            info["id"] = info["reuse"]
            continue
        while next_id in used_ids or next_id in existing_by_id:
            next_id += 1
        used_ids.add(next_id)
        info["id"] = next_id
        next_id += 1

    # 新词根文本（重名时补释义区分，例如两个 cid / man / mon）
    text_count = defaultdict(int)
    for k in assigned_keys:
        if new_roots[k]["reuse"] is None:
            text_count[display_root_text(k, roots_data)] += 1
    for k in assigned_keys:
        info = new_roots[k]
        if info["reuse"] is not None:
            continue
        txt = display_root_text(k, roots_data)
        meaning = MEANING_FIX.get(base_key(k)) or clean_meaning(roots_data[k].get("meaning"))
        if text_count[txt] > 1 or txt in used_texts:
            short = re.split(r"[，（(；;、]", meaning)[0][:4]
            txt = f"{txt}（{short}）"
        if txt in used_texts:
            txt = f"{txt}·{k}"
        info["rootText"] = txt
        info["meaningZh"] = meaning
        used_texts.add(txt)

    # 归集每个词根下的 CET 词
    root_words = defaultdict(list)
    for idx, item in enumerate(cet):
        w = item["spelling"]
        k = word_root_key.get(w)
        mnemonic = word_mnemonic.get(w, "")
        if k is None:
            item["rootId"] = 0
        else:
            info = new_roots[k]
            item["rootId"] = info["id"]
            root_words[info["id"]].append(item)
        if mnemonic:
            item["mnemonic"] = mnemonic
        elif "mnemonic" in item:
            del item["mnemonic"]

    # 重建 roots.json：保留原有 1~15，替换 101 以后的新词根
    out_roots = [r for r in existing_roots if r["id"] < NEW_ROOT_ID_START]
    out_by_id = {r["id"]: r for r in out_roots}

    def append_word_ids(root_obj, ids):
        cur = list(root_obj.get("rootWordIds") or [])
        for wid in ids:
            if wid not in cur:
                cur.append(wid)
        root_obj["rootWordIds"] = cur

    for k in assigned_keys:
        info = new_roots[k]
        words = sorted(root_words.get(info["id"], []), key=lambda x: x["id"])
        word_ids = [x["id"] for x in words]
        if info["reuse"] is not None:
            if word_ids:
                append_word_ids(out_by_id[info["id"]], word_ids)
            continue
        examples = [x["spelling"] for x in words]
        meaning = info["meaningZh"]
        if len(examples) >= 2:
            head = "、".join(examples[:4])
            story = f"词根 {info['rootText']} 表示“{meaning}”，记住它可以串记 {head}{' 等词' if len(examples) > 4 else ' 这些词'}。"
        else:
            story = f"词根 {info['rootText']} 表示“{meaning}”，记住它就能从词根理解 {examples[0]}。"
        out_roots.append({
            "id": info["id"],
            "rootType": "root",
            "rootText": info["rootText"],
            "meaningZh": meaning,
            "originZh": "",
            "storyZh": story,
            "rootWordIds": word_ids,
        })

    out_roots.sort(key=lambda r: r["id"])
    cet_path.write_text(json.dumps(cet, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    roots_path.write_text(json.dumps(out_roots, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")

    rooted = sum(1 for x in cet if x.get("rootId"))
    with_mn = sum(1 for x in cet if x.get("mnemonic"))
    new_cnt = sum(1 for k in assigned_keys if new_roots[k]["reuse"] is None)
    reuse_cnt = sum(1 for k in assigned_keys if new_roots[k]["reuse"] is not None)
    print(f"处理 {len(cet)} 词：带词根 {rooted}（{rooted * 100.0 / len(cet):.1f}%），带词根助记 {with_mn}")
    print(f"词根文件使用 {len(assigned_keys)} 个：复用已有手写 {reuse_cnt} 个，新增 {new_cnt} 个（roots.json 共 {len(out_roots)} 条）")
    if skipped_excluded:
        print(f"剔除明显误挂映射 {skipped_excluded} 条")
    print(f"写入：{cet_path.name}（{cet_path.stat().st_size / 1024:.0f} KB） / {roots_path.name}（{roots_path.stat().st_size / 1024:.1f} KB）")
    return 0


def candidates_raw(w: str, rows: dict, roots_data: dict):
    """words.csv 直接给出的词根 key（归一化后），仅用于打分加权。"""
    out = set()
    r = rows.get(w)
    if not r:
        return out
    rv = s(r.get("roots"))
    if not rv:
        return out
    for token in re.split(r"[;,/]", rv):
        token = token.strip().lower()
        base = re.split(r"[-=]", token)[0].strip()
        for cand in (token, base):
            if cand in roots_data:
                out.add(canonical(cand, roots_data))
                break
            for k in roots_data:
                if base_key(k) == base and k in (base + "-1", base + "-2"):
                    out.add(canonical(k, roots_data))
                    break
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description="用 engra 批量补 cet.json 词根与助记")
    ap.add_argument("--engra-dir", default=str(DEFAULT_ENGRA), help="engra 仓库目录（含 dict/roots 与 dict/words.csv）")
    ap.add_argument("--cet", default=str(DEFAULT_CET))
    ap.add_argument("--roots", default=str(DEFAULT_ROOTS))
    args = ap.parse_args()
    return build(args)


if __name__ == "__main__":
    raise SystemExit(main())
