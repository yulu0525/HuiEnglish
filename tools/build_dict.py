#!/usr/bin/env python3
"""ECDICT -> 慧英语 words.json 清洗脚本（内容生产工具，不进 App 运行时）。

用法：
    1. 下载 ECDICT（MIT 许可）：https://github.com/skywind3000/ECDICT
       解压得到 stardict.csv（约 77 万词条）
    2. python tools/build_dict.py stardict.csv huienglish-client/entry/src/main/resources/rawfile/words.json

筛选规则（与方案附录 A 一致）：
    - 只保留纯小写英文单词（a-z，长度 2-24，排除短语与专有名词）
    - 词频（bnc 或 frq 任一有值）排序取前 8000
    - tag 中出现 zk/gk/cet4/cet6/ky/toefl/ielts/gre 的优先入选
    - translation 取第一行中文释义，多项用“；”连接
    - 取词形变化 exchange 里的 0: 项作为 lemma（形如 0:pandas/1:p）
输出字段与客户端 WordEntry 对齐；音标取 phonetic，词根与例句由后续人工/AI 步骤补充。
"""
import csv
import json
import re
import sys
from pathlib import Path

WORD_RE = re.compile(r"^[a-z][a-z-]{1,23}$")
EXAM_TAGS = {"zk", "gk", "cet4", "cet6", "ky", "toefl", "ielts", "gre"}
TARGET_SIZE = 8000

# CEFR 粗略映射：按词频排名区间（上线前需抽检校正）
def cefr_of(rank: int) -> str:
    if rank <= 500:
        return "A1"
    if rank <= 1500:
        return "A2"
    if rank <= 3000:
        return "B1"
    if rank <= 5500:
        return "B2"
    if rank <= 7500:
        return "C1"
    return "C2"


def normalize_translation(raw: str) -> str:
    if not raw:
        return ""
    text = raw.replace("\\n", "\n").replace("\n", "；")
    lines = [line.strip(" ；;") for line in text.split("；") if line.strip(" ；;")]
    cleaned = []
    for line in lines[:3]:
        # 去掉 ecdict 的 "@" 标记与多余空白
        line = line.replace("@", "").strip()
        if line and line not in cleaned:
            cleaned.append(line)
    return "；".join(cleaned)[:480]


def lemma_from_exchange(exchange: str, spelling: str) -> str:
    if not exchange:
        return spelling
    for part in exchange.split("/"):
        if part.startswith("0:"):
            candidate = part[2:].strip().lower()
            if WORD_RE.match(candidate):
                return candidate
    return spelling


def main() -> int:
    if len(sys.argv) < 3:
        print(__doc__)
        return 1
    src = Path(sys.argv[1])
    dst = Path(sys.argv[2])
    if not src.exists():
        print(f"找不到输入文件：{src}")
        return 1

    rows = []
    with src.open("r", encoding="utf-8", errors="ignore", newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            word = (row.get("word") or "").strip()
            if not WORD_RE.match(word):
                continue
            bnc = int(row.get("bnc") or 0)
            frq = int(row.get("frq") or 0)
            rank = min(x for x in (bnc if bnc > 0 else 10 ** 9, frq if frq > 0 else 10 ** 9))
            tags = set((row.get("tag") or "").split())
            priority = len(tags & EXAM_TAGS)
            if rank == 10 ** 9 and priority == 0:
                continue
            rows.append({
                "word": word,
                "rank": rank if rank != 10 ** 9 else 99999,
                "priority": priority,
                "phonetic": (row.get("phonetic") or "").strip().strip("/"),
                "translation": normalize_translation(row.get("translation") or ""),
                "pos": (row.get("pos") or "").split(":")[0][:16],
                "exchange": row.get("exchange") or "",
                "oxford": int(row.get("oxford") or 0),
                "collins": int(row.get("collins") or 0),
            })

    # 优先考试词 + 有词频的词，按排名升序
    rows.sort(key=lambda r: (-r["priority"], r["rank"]))
    selected = rows[:TARGET_SIZE]

    words = []
    for idx, r in enumerate(selected, start=1):
        meaning = r["translation"]
        if not meaning:
            continue
        words.append({
            "id": idx,
            "spelling": r["word"],
            "lemma": lemma_from_exchange(r["exchange"], r["word"]),
            "phoneticUk": f"/{r['phonetic']}/" if r["phonetic"] else "",
            "phoneticUs": f"/{r['phonetic']}/" if r["phonetic"] else "",
            "pos": r["pos"],
            "meaningZh": meaning,
            "cefr": cefr_of(r["rank"]),
            "freqRank": r["rank"],
            "rootId": 0,
            "syllables": "",
            "stress": 0,
            "example": "",
            "exampleZh": "",
        })

    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_text(json.dumps(words, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"已生成 {len(words)} 词 -> {dst}（{dst.stat().st_size / 1024:.1f} KB）")
    print("下一步：用 CMU 发音词典补 syllables/stress，用自建 sentences.csv 补 example，再人工抽检 CEFR。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
