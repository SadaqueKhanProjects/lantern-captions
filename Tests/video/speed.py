"""Compare two trusted Lantern builds at real-time playback deadlines.

Print one JSON summary per speed. Agreement compares ordered captions between
builds at the same speed. It does not measure accuracy against a reference.
"""
import argparse
import json
import math
from pathlib import Path
import statistics
import subprocess
import tempfile
from typing import NamedTuple

BENCH = Path(__file__).with_name("bench")


class Trial(NamedTuple):
    metrics: dict
    text: list
    recognizers: list
    groups: list


def render(track, folder, speed):
    import numpy as np
    from make import encode
    from video_sets import quick

    # Change the entire track, including pauses. Give both workers the same
    # AAC file and keep the reader's 10 ms delivery schedule at every speed.
    if speed != 1:
        samples = np.fromfile(track, dtype="<i2").astype("f") / 32768
        faster = quick(samples, speed)
        track = folder / "changed.pcm"
        np.rint(np.clip(faster * 32768, -32768, 32767)).astype("<i2").tofile(track)
    movie = folder / "trial.mp4"
    encode(track, movie)
    return movie


def summarize(output):
    events = [json.loads(line) for line in output.splitlines()]
    if not events or events[-1]["type"] != "finished" or any(e["type"] == "error" for e in events):
        raise ValueError("Playback failed or did not finish")
    lines = [e for e in events if e["type"] == "caption"]
    if not lines:
        raise ValueError("No captions received. Use a video containing speech.")
    lag = sorted(line["lagMs"] for line in lines)
    try:
        text = [(c["sourceLanguage"], c["sourceText"], c["english"], c["chinese"],
                 c["pinyin"], c.get("literal")) for c in lines]
        recognizers = [c["recognizer"] for c in lines]
        groups = [c["mergedPhrases"] for c in lines]
    except KeyError as error:
        raise ValueError(f"Both workers must report {error.args[0]}") from error
    metrics = dict(captions=len(lines), medianLagMs=statistics.median(lag),
                   p95LagMs=lag[math.ceil(0.95 * len(lag)) - 1],
                   overOneSecond=sum(ms > 1000 for ms in lag),
                   warnings=sum(e["type"] == "warning" for e in events),
                   merges=sum(size - 1 for size in groups))
    return Trial(metrics, text, recognizers, groups)


def compare(movie, builds):
    results = {}
    for name, resources in builds:
        played = subprocess.run([BENCH, "play", movie, resources], stdout=subprocess.PIPE, check=True)
        results[name] = summarize(played.stdout)
    before, after = results["before"], results["after"]
    return dict(before=before.metrics, after=after.metrics, sameCaptions=before.text == after.text,
                sameRecognizers=before.recognizers == after.recognizers, sameGrouping=before.groups == after.groups)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("video", type=Path)
    parser.add_argument("before_resources", type=Path)
    parser.add_argument("after_resources", type=Path)
    parser.add_argument("--speeds", type=float, nargs="+", default=[1, 1.25, 1.5, 2])
    args = parser.parse_args()
    builds = [("before", args.before_resources), ("after", args.after_resources)]
    for name, resources in builds:
        if not (resources / "worker.py").is_file():
            parser.error(f"Supply a trusted Lantern Contents/Resources directory for {name}")
    if any(not 0.5 <= speed <= 2 for speed in args.speeds):
        parser.error("Use speeds from 0.5 to 2")
    with tempfile.TemporaryDirectory() as workspace:
        track = Path(workspace) / "original.pcm"
        subprocess.run([BENCH, "decode", args.video, track], check=True)
        for speed in args.speeds:
            with tempfile.TemporaryDirectory(dir=workspace) as trial:
                movie = render(track, Path(trial), speed)
                result = compare(movie, builds)
                print(json.dumps(dict(speed=speed, **result)), flush=True)
                builds.reverse()  # Alternate which worker runs first.


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"Video speed check failed. {error}")
