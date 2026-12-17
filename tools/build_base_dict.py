# -*- coding: utf-8 -*-
"""用开源分级词库补齐 cet.json 中缺失的基础/常用词。

背景：
    cet.json 原先只收录 ECDICT 中带 cet4/cet6 标签的词（5759 词），
    像 the/a/is/good/morning/city 等基础词不在四六级词表标签里，阅读时点词会提示“词库暂未收录”。
    本脚本从 RealKai42/qwerty-learner 的词库（public/dicts/*.json）读取小学/初中/高中/高频/新概念等
    带中文释义的词表，将缺失词追加到 cet.json 末尾，不改动原有词条（保留既有 id、例句与词根索引）。

用法：
    python tools/build_base_dict.py
    （若 tools/dict_src/ 下缺少文件，会自动通过 gh-proxy 镜像下载到该目录）
"""
import csv
import io
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RAW_DIR = ROOT / "huienglish-client" / "entry" / "src" / "main" / "resources" / "rawfile"
CET_PATH = RAW_DIR / "cet.json"
WORDS_PATH = RAW_DIR / "words.json"
SRC_DIR = ROOT / "tools" / "dict_src"
DEFAULT_ID_START = 20001

# 按优先级从高到低：越靠前，中文释义越优先；音标取第一个非空来源
SOURCES = [
    "common5000.json",
    "ZhongKaoHeXin.json",
    "GaoKao_3500.json",
    "Oxford3000.json",
    "OxfordVocabulary_juniorMiddleSH.json",
    "Longman_Communication_3000.json",
    "PEPXiaoXue3_1_T.json", "PEPXiaoXue3_2_T.json",
    "PEPXiaoXue4_1_T.json", "PEPXiaoXue4_2_T.json",
    "PEPXiaoXue5_1_T.json", "PEPXiaoXue5_2_T.json",
    "PEPXiaoXue6_1_T.json", "PEPXiaoXue6_2_T.json",
    "PEPChuZhong7_1_T.json", "PEPChuZhong7_2_T.json",
    "PEPChuZhong8_1_T.json", "PEPChuZhong8_2_T.json",
    "PEPChuZhong9_1_T.json",
    "PEPGaoZhong_1_T.json", "PEPGaoZhong_2_T.json", "PEPGaoZhong_3_T.json",
    "PEPGaoZhong_4_T.json", "PEPGaoZhong_5_T.json", "PEPGaoZhong_6_T.json",
    "PEPGaoZhong_7_T.json", "PEPGaoZhong_8_T.json", "PEPGaoZhong_9_T.json",
    "PEPGaoZhong_10_T.json", "PEPGaoZhong_11_T.json",
    "nce-new-1.json", "nce-new-2.json", "nce-new-3.json", "nce-new-4.json",
    "Oxford5000.json",
    "Level4luan_2_T.json",
]

URL_BASE = "https://gh-proxy.com/https://raw.githubusercontent.com/RealKai42/qwerty-learner/master/public/dicts/"
WORD_RE = re.compile(r"^[a-z][a-z'\-]{0,23}$")
ZH_RE = re.compile(r"[\u4e00-\u9fff]")
TAG_RE = re.compile(r"<[^>]+>")
POS_RE = re.compile(r"^(n|vt|vi|v|adj|adv|prep|conj|pron|art|num|int|interj|aux|modal|det)\.?\s*", re.I)


def ensure_sources() -> None:
    SRC_DIR.mkdir(parents=True, exist_ok=True)
    for name in SOURCES:
        path = SRC_DIR / name
        if path.exists() and path.stat().st_size > 100:
            continue
        print(f"下载 {name} ...")
        r = subprocess.run(
            ["curl", "-sL", "--max-time", "90", "-o", str(path), URL_BASE + name],
            capture_output=True,
        )
        if r.returncode != 0 or not path.exists() or path.stat().st_size <= 100:
            print(f"  下载失败：{name}")
            try:
                path.unlink(missing_ok=True)
            except Exception:
                pass


def clean_trans(items) -> str:
    if isinstance(items, str):
        items = [items]
    if not isinstance(items, list):
        return ""
    lines = []
    for it in items:
        text = TAG_RE.sub("", str(it or "")).strip()
        text = re.sub(r"\s+", " ", text)
        if text and text not in lines:
            lines.append(text)
        if len(lines) >= 3:
            break
    return "；".join(lines)[:480]


def clean_phonetic(raw: str) -> str:
    value = TAG_RE.sub("", str(raw or "")).strip().strip("/").strip()
    if not value:
        return ""
    value = value.replace("ә:", "ɜː").replace("ә", "ə").replace("'", "ˈ")
    return f"/{value}/"


def parse_pos(trans: list) -> str:
    if not trans:
        return ""
    first = TAG_RE.sub("", str(trans[0] or "")).strip()
    m = POS_RE.match(first)
    return m.group(1).lower() if m else ""


def load_source_entries() -> dict:
    """按 SOURCES 优先级合并：word -> {meaning, uk, us, pos, order}"""
    merged = {}
    order = 0
    for name in SOURCES:
        path = SRC_DIR / name
        if not path.exists():
            print(f"跳过缺失词源：{name}")
            continue
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except Exception as e:
            print(f"解析失败 {name}: {e}")
            continue
        if not isinstance(data, list):
            continue
        for item in data:
            if not isinstance(item, dict):
                continue
            word = str(item.get("name") or "").strip().lower()
            if not WORD_RE.match(word):
                continue
            trans = item.get("trans")
            if isinstance(trans, str):
                trans = [trans]
            if not isinstance(trans, list):
                continue
            meaning = clean_trans(trans)
            if not meaning or not ZH_RE.search(meaning):
                continue
            rec = merged.get(word)
            if rec is None:
                rec = {
                    "word": word,
                    "meaning": meaning,
                    "pos": parse_pos(trans),
                    "uk": clean_phonetic(item.get("ukphone") or ""),
                    "us": clean_phonetic(item.get("usphone") or ""),
                    "order": order,
                }
                merged[word] = rec
                order += 1
            else:
                # 只补齐缺失字段，不覆盖已有释义
                if not rec["uk"]:
                    rec["uk"] = clean_phonetic(item.get("ukphone") or "")
                if not rec["us"]:
                    rec["us"] = clean_phonetic(item.get("usphone") or "")
    return merged


def main() -> int:
    if not CET_PATH.exists():
        print(f"找不到 {CET_PATH}")
        return 1
    ensure_sources()

    cet = json.loads(CET_PATH.read_text(encoding="utf-8"))
    words = json.loads(WORDS_PATH.read_text(encoding="utf-8")) if WORDS_PATH.exists() else []
    existing = {str(x.get("spelling", "")).lower() for x in cet}
    existing |= {str(x.get("spelling", "")).lower() for x in words}
    next_id = max([int(x.get("id", 0)) for x in cet] + [DEFAULT_ID_START - 1]) + 1
    # 后续新词统一从 20001 起，便于与旧词（10001-15759）区分
    next_id = max(next_id, DEFAULT_ID_START)

    merged = load_source_entries()
    added = []
    for rec in merged.values():
        if rec["word"] in existing:
            continue
        entry = {
            "id": next_id,
            "spelling": rec["word"],
            "lemma": rec["word"],
            "phoneticUk": rec["uk"],
            "phoneticUs": rec["us"],
            "pos": rec["pos"],
            "meaningZh": rec["meaning"],
            "cefr": "",
            "freqRank": 0,
            "rootId": 0,
            "syllables": "",
            "stress": 0,
            "example": "",
            "exampleZh": "",
            "examTag": "",
        }
        added.append(entry)
        existing.add(rec["word"])
        next_id += 1

    if not added:
        print("没有需要补充的基础词")
        return 0

    cet.extend(added)
    CET_PATH.write_text(json.dumps(cet, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"已补充 {len(added)} 个基础/常用词，cet.json 共 {len(cet)} 词")
    print(f"文件大小：{CET_PATH.stat().st_size / 1024 / 1024:.2f} MB")
    for w in ("a", "an", "the", "is", "are", "be", "good", "morning", "city", "walk", "cannot", "people", "understand"):
        hit = next((x for x in cet if x["spelling"].lower() == w), None)
        print(f"  {w}: {hit['meaningZh'][:40] if hit else 'MISSING'} | {hit['phoneticUk'] if hit else ''}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
