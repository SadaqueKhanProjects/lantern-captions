"""Build the offline Mandarin dictionary from a verified CC-CEDICT snapshot."""

import argparse
import hashlib
import re
import sqlite3
import tempfile
import unicodedata
from contextlib import closing
from functools import lru_cache
from pathlib import Path
from urllib.request import urlopen

# The mirror pins the bytes of MDBG's 2026-12-26 export, unlike the rolling download.
REVISION = "bf677066d31a49ecc65cedc85e6707a8b0fe41c7"
SOURCE = f"https://raw.githubusercontent.com/rhcarvalho/cedict/{REVISION}/cedict_1_0_ts_utf-8_mdbg.txt"
DIGEST = "aae3c23776e75fb717b80a6b3b19700d05a2067a6abced73822ff2945b91416d"
CACHE = Path(__file__).resolve().parents[1] / ".build" / "cedict" / f"{REVISION}.txt"

ENTRY = re.compile(r"\S+ ([㐀-䶿一-鿿𠀀-𲎯]+) \[([^\]]+)\] /(.+)/")
SKIP = re.compile(
    r"^(?:\([^()]+\) )*(?:CL:|(?:\w+ ){0,3}variant of |see (?:also[: ]|[㐀-鿿])|"
    r"used in (?:[㐀-鿿]|place names)|(?:two-character )?surname\b|\(surname\)|"
    r"(?:also|taiwan|tw|colloquial) (?:pr\.|written|pronounced)|same as |"
    r"abbr\. (?:for|of|to) |erhua form of |opposite:|also known as [㐀-鿿])", re.I
)

# CC-CEDICT orders readings alphabetically. Put conversational readings first
# when the caller has no pronunciation hint, without deleting alternatives.
PREFERRED = {
    "吗": "ma", "吧": "ba", "听": "tīng", "啊": "a", "地": "dì", "看": "kàn", "着": "zhe",
    "觉": "jué", "要": "yào", "说": "shuō", "读": "dú", "行": "xíng", "东西": "dōng xi",
}


def snapshot(path):
    if path.exists():
        data = path.read_bytes()
        if hashlib.sha256(data).hexdigest() == DIGEST:
            return data
    with urlopen(SOURCE, timeout=90) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != DIGEST:
        raise ValueError("CC-CEDICT checksum mismatch")
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as staging:
        download = Path(staging) / "download"
        download.write_bytes(data)
        download.replace(path)
    return data


@lru_cache(maxsize=None)
def syllable(token):
    stem = token[:-1].lower().replace("u:", "ü")
    if token[-1] == "5":
        return stem
    # Pinyin marks a, then e, then the o in ou, otherwise the final vowel.
    vowel = next((ch for ch in ("a", "e", "ou") if ch in stem), None)
    if vowel:
        index = stem.index(vowel)
    else:
        index = max((i for i, ch in enumerate(stem) if ch in "iouü"), default=len(stem) - 1)
    mark = "\u0304\u0301\u030c\u0300"[int(token[-1]) - 1]
    return unicodedata.normalize("NFC", stem[:index + 1] + mark + stem[index + 1:])


def tone_marks(reading):
    tokens = re.findall(r"[a-zA-Z:ü]+[1-5]", reading)
    if "".join(tokens) != reading.replace(" ", "") or "xx5" in tokens:
        return ""
    # r5 modifies the preceding syllable. A separate 儿 (er2) keeps its tone.
    return re.sub(r" r\b", "r", " ".join(syllable(token) for token in tokens))


def clean_sense(text):
    # Preserve explanations such as "(completed action marker)" for particles.
    text = re.sub(r"\((?:CL:|Note:|also written|[^()]*\[)[^()]*\)", "", text)
    text = re.sub(r"^\((?:bound form|coll\.|loanword|pronoun|adjective)\) ", "", text).strip()
    if SKIP.match(text):
        return ""
    text = re.sub(r"\S+\|([^ |\[]+)", r"\1", text)
    text = re.sub(r"\[[^\]]+\]", "", text)
    text = re.sub(r"\bsb\b", "someone", text)
    text = re.sub(r"\bsth\b", "something", text)
    text = re.sub(r"\s+", " ", text).strip(" ;,")
    if re.fullmatch(r"\([^()]+\)", text):
        text = text[1:-1]
    text = re.sub(r"\.{3,}", "…", text)
    return text if re.search("[a-zA-Z]", text) else ""


def entries(lines):
    ordinary, names = {}, {}
    erhua = {}
    for line in lines:
        match = ENTRY.fullmatch(line.strip())
        if not match:
            continue
        word, reading, definition = match.groups()
        pinyin = tone_marks(reading)
        if not pinyin:
            continue
        key = (word, pinyin)
        if definition.startswith(("erhua variant of ", "erhua form of ")) and word.endswith("儿"):
            erhua[key] = (word[:-1], pinyin[:-1])
        senses = {}
        for part in definition.split("/"):
            for sense in re.split(r";\s+(?![^()]*\))", clean_sense(part)):
                if sense:
                    senses[sense] = None
        if senses:
            target = names if reading[0].isupper() else ordinary
            target.setdefault(key, {}).update(senses)

    # Resolve common 儿 cross-references like 一点儿 without showing raw codes.
    for key, base in erhua.items():
        if base in ordinary:
            ordinary.setdefault(key, ordinary[base])
    # Keep names like 北京, but never let a name obscure a common word.
    name_only = names.keys() - ordinary.keys()
    for key, senses in names.items():
        ordinary.setdefault(key, senses)

    def priority(key):
        word, pinyin = key
        return word, key in name_only, pinyin != PREFERRED.get(word)

    for key in sorted(ordinary, key=priority):
        yield key[0], key[1], " / ".join(ordinary[key])


def build(output, cache=CACHE):
    data = snapshot(cache)
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as staging:
        database = Path(staging) / "Dictionary.sqlite3"
        with closing(sqlite3.connect(database)) as db, db:
            db.execute("CREATE TABLE entries(word TEXT NOT NULL, pinyin TEXT NOT NULL, gloss TEXT NOT NULL)")
            db.executemany("INSERT INTO entries VALUES (?, ?, ?)", entries(data.decode("utf-8").splitlines()))
            db.execute("CREATE INDEX entries_word ON entries(word)")
            count = db.execute("SELECT count(*) FROM entries").fetchone()[0]
            if count < 100_000:
                raise ValueError("CC-CEDICT did not produce a complete dictionary")
        database.replace(output)
    return count


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    try:
        print(f"Built {build(parser.parse_args().output):,} Mandarin dictionary entries")
    except (OSError, ValueError, sqlite3.Error) as exc:
        raise SystemExit(f"Dictionary setup failed: {exc}") from exc
