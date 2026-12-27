"""Opt-in developer download of 24 LibriSpeech and 24 Korean FLEURS clips.

LibriSpeech by Panayotov et al. (https://openslr.org/12/) and Google FLEURS
by Conneau et al. (https://huggingface.co/datasets/google/fleurs) are CC BY 4.0.
https://creativecommons.org/licenses/by/4.0/. Excerpts converted to 16 kHz PCM.
"""
import argparse
import csv
import hashlib
import io
import json
import tarfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.request import urlopen

import av
import numpy as np

LIBRI = "71cacbfb7e2354c4226d01e70d77d5fca3d04ba1"
FLEURS = "70bb2e84b976b7e960aa89f1c648e09c59f894dd"
# The manifest hash covers the transcript, clip order and each decoded PCM hash.
MANIFEST = {
    "en": "62ecc0246bce6b4cac5de08176372d3bfc7feef7828c32cfb7ecc85898d80371",
    "confirm": "8a9264f9e6b757d2e3b1bdb13a132537155deaeea2dcefaf63f89168e139f74e",
    "ko": "63ba22dcdcab082b55cbd6bb88e9675f80466267c9b9169f962bbef4269571b4",
}


def fetch(url, limit=1_250_000):
    for attempt in range(3):
        try:
            with urlopen(url, timeout=120) as response:
                data = response.read(limit + 1)
            if not data or len(data) > limit:
                raise ValueError("Unexpected download size")
            return data
        except OSError:
            if attempt == 2:
                raise
            time.sleep(1 + attempt)


def english(confirm=False):
    # Fixed test rows, one clip per speaker. Fetch only the required pages.
    indices = {
        "clean": [0, 204, 261, 400, 428, 600, 620, 663, 805, 807, 881, 1001],
        "other": [0, 201, 281, 400, 406, 605, 665, 696, 802, 864, 1013, 1204],
    }
    if confirm:
        indices = {
            "clean": [1045, 1204, 1242, 1288, 1409, 1440, 1474, 1607, 1673, 1800, 1830, 1868],
            "other": [1216, 1248, 1405, 1449, 1608, 1668, 1803, 1884, 2002, 2044, 2201, 2278],
        }
    server = "https://datasets-server.huggingface.co"
    prefix = f"{server}/cached-assets/openslr/librispeech_asr/--/{LIBRI}/"

    def page(key):
        split, start = key
        url = (f"{server}/rows?dataset=openslr%2Flibrispeech_asr&config={split}"
               f"&split=test&offset={start}&length=100")
        return {entry["row_idx"]: entry["row"] for entry in json.loads(fetch(url))["rows"]}

    def clip(key):
        split, idx = key
        row = pages[split, idx // 200 * 200][idx]
        url = row["audio"][0]["src"]
        if not url.startswith(prefix):
            raise ValueError("LibriSpeech asset revision changed")
        with av.open(io.BytesIO(fetch(url)), format="flac") as container:
            frames = []
            for frame in container.decode(audio=0):
                if (frame.sample_rate, frame.format.name, len(frame.layout.channels)) != (16000, "s16", 1):
                    raise ValueError("Unexpected LibriSpeech audio format")
                frames.append(frame.to_ndarray().astype("<i2", copy=False).tobytes())
        return b"".join(frames), dict(text=row["text"], voice=f'LibriSpeech-{row["speaker_id"]}',
                                      source=f'https://www.openslr.org/12/#test-{split}/{row["id"]}',
                                      split=split, row=idx, id=row["id"])

    keys = [(split, idx) for split, rows in indices.items() for idx in rows]
    offsets = sorted({(split, idx // 200 * 200) for split, idx in keys})
    with ThreadPoolExecutor(max_workers=4) as pool:
        pages = dict(zip(offsets, pool.map(page, offsets)))
        return list(pool.map(clip, keys))


def fleurs(path, digest, limit=1_250_000):
    data = fetch(f"https://huggingface.co/datasets/google/fleurs/resolve/{FLEURS}/data/{path}", limit)
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f"Hash mismatch for {path}")
    return io.BytesIO(data)


def rows(locale, digest):
    data = fleurs(f"{locale}/dev.tsv", digest)
    return csv.reader(io.TextIOWrapper(data, encoding="utf-8"), delimiter="\t", quoting=csv.QUOTE_NONE)


def korean():
    meta = {r[1]: r for r in rows("ko_kr", "6b236de107c6a1672233f6d710d26adfdb55570a3e6e35aca9dc4ff2be01cea4")}
    en = {r[0]: r[2] for r in rows("en_us", "9d57ee7e91e9d4c92edb39f6bbea668ef8dc2a3ff96eb510d5580b2ad05d17ec")}
    zh = {r[0]: r[2] for r in rows("cmn_hans_cn", "6b4efd804b543048feb278db06f3b58b5ea171cdd4ba072e328ad630ca25384b")}
    # Shortest 24 unique prompts with parallel reference translations.
    chosen, seen = {}, set()
    for key, name, text, _, _, length, gender in sorted(meta.values(), key=lambda r: (int(r[5]), r[1])):
        if key in seen or key not in en or key not in zh:
            continue
        if text.startswith('"') and text.endswith('"'):
            text = text[1:-1].replace('""', '"')
        chosen[name] = dict(text=text, voice="FLEURS-ko-" + gender.lower(), source="google/fleurs ko_kr dev/" + name,
                            english=en[key], chinese=zh[key], sentence_id=int(key), seconds=int(length) / 16000,
                            gender=gender)
        seen.add(key)
        if len(chosen) == 24:
            break

    audio = fleurs("ko_kr/audio/dev.tar.gz",
                   "496edcb5323e75b4a2830f5b5623684a0baf86d3728101853fd4fe503372157c", 130_000_000)
    clips = {}
    with tarfile.open(fileobj=audio, mode="r|gz") as archive:
        for member in archive:
            name = Path(member.name).name
            if name not in chosen or not member.isfile():
                continue
            raw = archive.extractfile(member).read()
            if raw[20:36] != bytes.fromhex("03000100803e000000fa000004002000") or raw[50:54] != b"data":
                raise ValueError("Expected 16 kHz mono float WAV")
            samples = np.frombuffer(raw, dtype="<f4", offset=58)
            if len(samples) != int(meta[name][5]):
                raise ValueError("Korean clip duration changed")
            clips[name] = np.clip(np.rint(samples * 32768), -32768, 32767).astype("<i2").tobytes()
    return [(clips[name], row) for name, row in chosen.items()]


def save(folder, lang, clips):
    records = []
    for index, (pcm, row) in enumerate(clips, 1):
        entry = dict(file=f"{index:02d}.pcm", **row)
        entry["seconds"] = len(pcm) / 32000
        entry["sha256"] = hashlib.sha256(pcm).hexdigest()
        records.append(entry)
    manifest = (json.dumps(records, ensure_ascii=(lang != "ko"), indent=2) + "\n").encode()
    if hashlib.sha256(manifest).hexdigest() != MANIFEST[lang]:
        raise ValueError(f"{lang} benchmark changed. Refusing to publish different fixtures.")
    folder.mkdir(mode=0o700)
    for row, (pcm, _) in zip(records, clips):
        with (folder / row["file"]).open("xb") as stream:
            stream.write(pcm)
    with (folder / "manifest.json").open("xb") as stream:
        stream.write(manifest)
    print(f"Verified {len(records)} clips in {folder}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Scratch directory. Existing fixture folders are never overwritten.")
    parser.add_argument("--language", choices=["en", "ko", "confirm"],
                        help="Default downloads both languages. Use confirm for 24 more English speakers.")
    args = parser.parse_args()
    languages = [args.language] if args.language else ["en", "ko"]
    args.output.mkdir(mode=0o700, parents=True, exist_ok=True)
    targets = {lang: args.output / ("ko-human" if lang == "ko" else "en-human") for lang in languages}
    for folder in targets.values():
        if folder.exists() or folder.is_symlink():
            parser.error(f"Use a fresh destination. Already present at {folder}")
    for lang, folder in targets.items():
        save(folder, lang, korean() if lang == "ko" else english(confirm=lang == "confirm"))
