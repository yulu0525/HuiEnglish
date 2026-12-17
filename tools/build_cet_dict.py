# -*- coding: utf-8 -*-
"""ECDICT (MIT) -> 慧英语四六级词库 cet.json 生成脚本。

用法：
    1. 下载 ECDICT（MIT 许可，约 66MB）：
       https://raw.githubusercontent.com/skywind3000/ECDICT/master/ecdict.csv
       保存为 tools/ecdict.csv（或运行时用第一个参数指定路径）
    2. python tools/build_cet_dict.py [ecdict.csv] [输出路径]

筛选规则：
    - tag 字段包含 cet4 或 cet6（空格分隔的标签）
    - 仅保留纯小写英文单词（允许连字符，长度 2-24）
    - 中文释义非空，按换行拆成最多 3 条用“；”连接
输出字段与客户端 WordEntry 对齐，id 从 10001 起（避开 words.json 的 1-40），
并额外带 examTag（cet4 / cet6 / cet4,cet6）供前端按考试筛选。
"""
import csv
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_SRC = ROOT / "tools" / "ecdict.csv"
DEFAULT_DST = ROOT / "huienglish-client" / "entry" / "src" / "main" / "resources" / "rawfile" / "cet.json"
WORD_RE = re.compile(r"^[a-z][a-z-]{1,23}$")
ID_START = 10001
EXAM_TAG_CN = {"cet4": "CET4", "cet6": "CET6"}


def normalize_translation(raw: str) -> str:
    if not raw:
        return ""
    text = raw.replace("\\n", "\n").replace("\r", "")
    lines = [line.strip(" ；;") for line in text.split("\n") if line.strip(" ；;")]
    cleaned = []
    for line in lines[:3]:
        line = line.replace("@", "").strip()
        if line and line not in cleaned:
            cleaned.append(line)
    return "；".join(cleaned)[:480]


def normalize_phonetic(raw: str) -> str:
    value = (raw or "").strip().strip("/").strip()
    if not value:
        return ""
    # ECDICT 音标里混用了西里尔字母 ә、半角冒号和直撇号，统一成标准 IPA
    value = value.replace("ә:", "ɜː").replace("ә", "ə").replace("'", "ˈ")
    return f"/{value}/"


def parse_pos(raw: str) -> str:
    if not raw:
        return ""
    first = raw.split("/")[0].split(":")[0].strip()
    return first[:16]


def main() -> int:
    src = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_SRC
    dst = Path(sys.argv[2]) if len(sys.argv) > 2 else DEFAULT_DST
    if not src.exists():
        print(f"找不到 ECDICT 文件：{src}")
        print("请先下载：https://raw.githubusercontent.com/skywind3000/ECDICT/master/ecdict.csv")
        return 1

    rows = []
    with src.open("r", encoding="utf-8", errors="ignore", newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            word = (row.get("word") or "").strip()
            if not WORD_RE.match(word):
                continue
            tags = set((row.get("tag") or "").lower().split())
            exam_tags = [t for t in ("cet4", "cet6") if t in tags]
            if not exam_tags:
                continue
            meaning = normalize_translation(row.get("translation") or "")
            if not meaning:
                continue
            bnc = int(row.get("bnc") or 0)
            frq = int(row.get("frq") or 0)
            candidates = [x for x in (bnc, frq) if x > 0]
            rank = min(candidates) if candidates else 99999
            phonetic = normalize_phonetic(row.get("phonetic") or "")
            rows.append({
                "word": word,
                "examTag": ",".join(exam_tags),
                "phonetic": phonetic,
                "meaning": meaning,
                "pos": parse_pos(row.get("pos") or ""),
                "rank": rank,
            })

    # 按词频排序，常用词在前，便于词表浏览
    rows.sort(key=lambda r: (r["rank"], r["word"]))

    out = []
    for idx, r in enumerate(rows, start=ID_START):
        out.append({
            "id": idx,
            "spelling": r["word"],
            "lemma": r["word"],
            "phoneticUk": r["phonetic"],
            "phoneticUs": r["phonetic"],
            "pos": r["pos"],
            "meaningZh": r["meaning"],
            "cefr": "",
            "freqRank": r["rank"],
            "rootId": 0,
            "syllables": "",
            "stress": 0,
            "example": "",
            "exampleZh": "",
            "examTag": r["examTag"],
        })

    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    c4 = sum(1 for x in out if "cet4" in x["examTag"])
    c6 = sum(1 for x in out if "cet6" in x["examTag"])
    both = sum(1 for x in out if "cet4" in x["examTag"] and "cet6" in x["examTag"])
    print(f"已生成 {len(out)} 词 -> {dst}（{dst.stat().st_size / 1024:.1f} KB）")
    print(f"CET4={c4} CET6={c6} 同时属于四六级={both}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
