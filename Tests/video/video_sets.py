"""Encode benchmark videos, then split their AAC tracks at the original turn boundaries.

Pass the directory made by Tests/video/bench download. The 24 speaker clips
for each language appear in both an original and a more difficult version.
A shorter alternating-language video is for playback testing.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

import av
import numpy as np

RATE = 16_000
DATASETS = ("en-human", "ko-human")


def quick(samples, speed=1.25):
    """Change tempo without changing pitch."""
    graph = av.filter.Graph()
    source = graph.add_abuffer(sample_rate=RATE, format="fltp", layout="mono")
    tempo = graph.add("atempo", str(speed))
    sink = graph.add("abuffersink")
    graph.link_nodes(source, tempo, sink)
    graph.configure()
    frame = av.AudioFrame.from_ndarray(samples[None, :], format="fltp", layout="mono")
    frame.sample_rate = RATE
    source.push(frame)
    source.push(None)
    parts = []
    while True:
        try:
            parts.append(sink.pull().to_ndarray().ravel())
        except av.error.EOFError:
            return np.concatenate(parts)


def change(signal, effect, seed):
    if effect in ("fast", "hard"):
        signal = quick(signal)
    if effect in ("noise", "hard"):
        # Filtered Gaussian noise at 12 dB SNR followed by a 105 ms echo.
        rng = np.random.default_rng(seed)
        noise = np.convolve(rng.standard_normal(len(signal)), [0.25, 0.5, 0.25], "same")
        level = np.linalg.norm(signal) * 10 ** (-12 / 20)
        signal = signal + noise * level / np.linalg.norm(noise)
        signal[1680:] += 0.25 * signal[:-1680]
    signal *= min(1.0, 0.98 / np.max(np.abs(signal)))
    return np.rint(signal * 32768).astype("<i2").tobytes()


def decode(movie):
    with av.open(str(movie)) as container:
        for frame in container.decode(audio=0):
            if frame.sample_rate != RATE or len(frame.layout.channels) != 1:
                raise ValueError(f"Unexpected audio format in {movie}")
            samples = np.clip(frame.to_ndarray().ravel(), -1, 0.99996)
            yield np.rint(samples * 32768).astype("<i2").tobytes()


def create(base, manifests, selection, output, bench):
    out = base / output
    out.mkdir(mode=0o700)
    track = bytearray(16_000)  # Half a second of silence before the first turn.
    rows = []
    for dataset, index, effect in selection:
        item = manifests[dataset][index - 1]
        path = base / dataset / f"{index:02d}.pcm"
        if path.name != item["file"] or path.is_symlink() or not path.is_file():
            raise ValueError(f"Invalid fixture path for {dataset} clip {index}")
        raw = path.read_bytes()
        if hashlib.sha256(raw).hexdigest() != item["sha256"]:
            raise ValueError(f"Fixture changed at {path}")
        signal = np.frombuffer(raw, dtype="<i2").astype("f") / 32768
        data = change(signal, effect, 4100 + index)
        row = dict(item)
        row.update(ordinal=index, effect=effect, language=dataset[:2], start=len(track) // 2,
                   end=(len(track) + len(data)) // 2, file=f"{len(rows) + 1:02d}.pcm")
        rows.append(row)
        track.extend(data)
        track.extend(bytes(22_400))  # 700 ms of silence between turns.

    source = out / "source.pcm"
    movie = out / "test.mp4"
    source.write_bytes(track)
    subprocess.run([bench, "make", source, movie], check=True)
    pcm = b"".join(decode(movie))
    if abs(len(pcm) - len(track)) > 2048:
        raise ValueError("AAC duration changed by more than one frame")
    for row in rows:
        segment = pcm[2 * row["start"]:2 * row["end"]]
        row.update(sha256=hashlib.sha256(segment).hexdigest(), seconds=len(segment) / (2 * RATE))
        (out / row["file"]).write_bytes(segment)
    (out / "manifest.json").write_text(json.dumps(rows, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"{output} {len(track) / (2 * RATE):.3f} seconds", flush=True)


def trials(datasets=DATASETS):
    # Fix trial order before tuning. Reserve even source indices for evaluation.
    mixed = [(name, index, effect)
             for index, effect in [(2, "original"), (4, "fast"), (14, "noise"), (20, "hard")]
             for name in DATASETS]
    if len(datasets) == 2:
        yield "mixed", mixed
    for name in datasets:
        for label, effects in [("original", ["original"]), ("challenge", ["fast", "noise", "hard"])]:
            clips = [(name, n, effects[(n - 1) % len(effects)]) for n in range(1, 25)]
            yield name[:3] + label, clips


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", type=Path)
    parser.add_argument("--language", choices=["en", "ko"], help="Build just one language, omitting mixed")
    parser.add_argument("bench", type=Path, nargs="?", default=Path(__file__).with_name("bench"))
    args = parser.parse_args()
    manifests = {}
    for name in ([args.language + "-human"] if args.language else DATASETS):
        path = args.base / name / "manifest.json"
        if path.parent.is_symlink() or path.is_symlink() or not path.is_file():
            parser.error(f"Missing or invalid fixture manifest at {path}")
        manifests[name] = json.loads(path.read_text(encoding="utf-8"))
        if len(manifests[name]) != 24:
            parser.error(f"Expected 24 clips in {name}")
    for output, _ in trials(manifests):
        target = args.base / output
        if target.exists() or target.is_symlink():
            parser.error(f"Refusing to overwrite {target}")
    for output, selection in trials(manifests):
        create(args.base, manifests, selection, output, args.bench.resolve(strict=True))


if __name__ == "__main__":
    main()
