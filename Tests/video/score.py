"""Score local 16 kHz mono signed little-endian PCM clips without a playback deadline.

Run from the repo root with .venv/bin/python Tests/video/score.py FOLDER [FOLDER ...].
Each folder's manifest.json is a list of {file, text} rows. Use language "en",
"ko" or "zh" per row, with simplified references for Mandarin. "korean" can replace
"text". Optional "english" and "chinese" references go into the local review JSON.
Use trusted Lantern resources only. This imports worker.py with the repo venv.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import statistics
import sys
import time
import unicodedata
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]


def load_worker(resources):
    if resources:
        sys.path.insert(0, str(resources.resolve(strict=True)))
        import worker
        models = worker.Models(resources / "models")
    else:
        from engine import worker
        models = worker.Models(ROOT / "models")
    models.warm_up()
    return worker, models


def tokens(text, lang):
    text = unicodedata.normalize("NFC", text).lower().replace("’", "'")
    if lang == "en":
        return re.findall(r"[a-z0-9']+", text)
    # CER ignores spaces and punctuation but keeps numbers and embedded Latin text.
    return re.findall(r"[가-힣a-z0-9]" if lang == "ko" else r"[一-鿿a-z0-9]", text)


def distance(reference, heard):
    """Count insertions, deletions and substitutions in words or characters."""
    costs = list(range(len(heard) + 1))
    for i, word in enumerate(reference):
        row = [i + 1]
        for j, actual in enumerate(heard):
            row.append(min(costs[j + 1] + 1, row[-1] + 1, costs[j] + (actual != word)))
        costs = row
    return costs[-1]


def recognized_text(captions, lang, korean=""):
    """Score source speech only. A translation can also match the reference."""
    if lang == "ko":
        return korean
    # Mandarin uses the displayed reading after script normalisation.
    key = "chinese" if lang == "zh" else "english"
    return " ".join(c[key] for c in captions if c["sourceLanguage"] == lang)


def blocks(raw, worker):
    block = 2 * worker.BATCH
    for start in range(0, len(raw), block):
        end = min(start + block, len(raw))
        yield raw[start:end], end / (2 * worker.RATE), end == len(raw)


def transcribe(worker, models, raw):
    """Capture Korean ASR before translation without changing the app protocol."""
    captions, korean = [], []
    decode = models.korean.decoder.decode

    def record(*args, **kwargs):
        readings = decode(*args, **kwargs)
        if readings:
            korean.append(readings[0].text)
        return readings

    models.language = models.speech.previous = None
    last_end = None
    # Older bundles used the same pause threshold for every language.
    context_gap = getattr(worker, "context_gap", lambda _: worker.CONTEXT_GAP)
    # Disable the runtime-specific overload fallback in both builds. Measure
    # actual device timing separately using the unmodified streaming worker.
    with patch.object(models.korean.decoder, "decode", record), patch.object(worker, "monotonic", lambda: 0.0):
        for phrase in worker.phrases(blocks(raw, worker), models.vad):
            continuous = last_end is not None and phrase.started - last_end < context_gap(models.language)
            caption = models.caption(phrase.samples, continuous=continuous, can_refine=lambda: True)
            if caption:
                captions.append(caption)
            last_end = phrase.ended if caption else None
    return captions, " ".join(korean)


def score_clip(worker, models, path, row, ordinal, zh_distance):
    ref = row.get("korean") or row["text"]
    lang = row.get("language") or ("ko" if re.search("[가-힣]", ref) else "zh" if re.search("[一-鿿]", ref) else "en")
    if not path.is_file() or path.is_symlink() or path.suffix != ".pcm":
        raise ValueError(f"Expected a regular .pcm fixture at {path}")
    raw = path.read_bytes()
    if "sha256" in row and hashlib.sha256(raw).hexdigest() != row["sha256"]:
        raise ValueError(f"Fixture changed at {path}")
    reference = tokens(ref, lang) if lang in ("en", "ko", "zh") else []
    if not reference or not raw or len(raw) % 2:
        raise ValueError(f"Invalid language, reference or PCM in {path}")
    start = time.monotonic()
    captions, korean = transcribe(worker, models, raw)
    elapsed = time.monotonic() - start
    languages = [c["sourceLanguage"] for c in captions]
    heard = recognized_text(captions, lang, korean)
    chinese = "".join(c["chinese"] for c in captions)
    result = dict(
        n=ordinal, file=path.name, voice=row.get("voice"), rate=row.get("rate"),
        language=lang, ref=ref, hyp=heard, reference_en=row.get("english", ref if lang == "en" else None),
        reference_zh=row.get("chinese"), en=" ".join(c["english"] for c in captions), zh=chinese,
        pinyin=" ".join(c["pinyin"] for c in captions), languages=languages,
        edits=distance(reference, tokens(heard, lang)), units=len(reference),
        missed=not captions, language_ok=bool(captions) and all(v == lang for v in languages),
        hanzi_ok=bool(captions) and all(re.search("[一-鿿]", c["chinese"]) for c in captions),
        pinyin_ok=bool(captions) and all(re.search("[a-z]", unicodedata.normalize("NFD", c["pinyin"]).lower())
                                         for c in captions),
        audio_s=len(raw) / (2 * worker.RATE), compute_s=round(elapsed, 4),
    )
    if zh_distance and (target := tokens(row.get("chinese") or "", "zh")):
        result.update(zh_edits=distance(target, tokens(chinese, "zh")), zh_units=len(target))
    return result


def summary(rows):
    # All clip counts include misses in the denominator. Sum edits before division.
    counts = {key: sum(r[key] for r in rows)
              for key in ("edits", "units", "language_ok", "missed", "hanzi_ok", "pinyin_ok")}
    counts["clips"] = len(rows)
    counts["metric"] = "WER" if rows[0]["language"] == "en" else "CER"
    counts["error_rate"] = counts["edits"] / counts["units"]
    counts["median_compute_s"] = statistics.median(r["compute_s"] for r in rows)
    if any("zh_units" in r for r in rows):
        counts["zh_edits"] = sum(r.get("zh_edits", 0) for r in rows)
        counts["zh_units"] = sum(r.get("zh_units", 0) for r in rows)
    return counts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folders", type=Path, nargs="+")
    parser.add_argument("--resources", type=Path, help="Lantern.app/Contents/Resources, default is repo engine")
    parser.add_argument("--out", type=Path, help="Local review JSON with clip text and translations")
    parser.add_argument("--split", choices=("all", "odd", "even"), default="all",
                        help="Numeric filename parity, falling back to 1-based manifest order")
    parser.add_argument("--zh-distance", action="store_true",
                        help="Report Mandarin character edits for wording comparison only, never semantic accuracy")
    args = parser.parse_args()
    if args.out and (args.out.exists() or args.out.is_symlink()):
        parser.error(f"Refusing to overwrite {args.out}")
    if args.resources and not (args.resources / "worker.py").is_file():
        parser.error("Supply the Resources directory of a trusted Lantern build")
    worker, models = load_worker(args.resources)
    reports = []
    for folder in args.folders:
        manifest = folder / "manifest.json"
        if folder.is_symlink() or manifest.is_symlink() or not manifest.is_file():
            parser.error(f"Expected a fixture manifest at {manifest}")
        rows = json.loads(manifest.read_text(encoding="utf-8"))
        clips = []
        for index, row in enumerate(rows, 1):
            if Path(row["file"]).name != row["file"]:
                parser.error(f"Expected a local filename in {manifest}, clip {index}")
            path = folder / row["file"]
            n = int(path.stem) if path.stem.isdecimal() else index
            if args.split != "all" and args.split != ("odd" if n % 2 else "even"):
                continue
            clips.append(score_clip(worker, models, path, row, n, args.zh_distance))
        if not clips:
            parser.error(f"No matching clips in {folder}")
        for lang in sorted({r["language"] for r in clips}):
            subset = [r for r in clips if r["language"] == lang]
            s = summary(subset)
            reports.append(dict(dataset=folder.name, language=lang, summary=s, clips=subset))
            extra = ""
            if "zh_units" in s:
                extra = f" | Mandarin wording edits {s['zh_edits']}/{s['zh_units']} (nonsemantic)"
            print(f"{folder.name} {lang} {args.split} | {s['metric']} {s['error_rate']:.2%} "
                  f"({s['edits']}/{s['units']}) | language {s['language_ok']}/{s['clips']} "
                  f"| missed {s['missed']} | Hanzi {s['hanzi_ok']}/{s['clips']} "
                  f"| pinyin {s['pinyin_ok']}/{s['clips']} | median compute {s['median_compute_s']:.3f}s"
                  f"{extra}", flush=True)
    if args.out:
        report = dict(split=args.split, engine="bundle" if args.resources else "repo", datasets=reports)
        with args.out.open("x", encoding="utf-8") as stream:
            stream.write(json.dumps(report, ensure_ascii=False, indent=2) + "\n")


if __name__ == "__main__":
    sys.path.insert(0, str(ROOT))
    main()
