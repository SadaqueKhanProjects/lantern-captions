"""Render mono s16le, 16 kHz test speech as an H.264/AAC video with a moving level meter."""
import argparse
from fractions import Fraction
from pathlib import Path

import av
import numpy as np

RATE, FPS = 16000, 10
WIDTH, HEIGHT = 480, 270


def meter(heights, index):
    pixels = np.full((HEIGHT, WIDTH, 3), (14, 28, 36), dtype=np.uint8)
    pixels[227:230, 32:448] = (54, 71, 82)
    pixels[227:230, 32:32 + round(416 * (index + 1) / len(heights))] = (249, 176, 86)
    for offset in range(-20, 21):
        if 0 <= index + offset < len(heights):
            x, y = 240 + 10 * offset, heights[index + offset]
            color = (87, 209, 172) if offset < 0 else (70, 99, 114)
            pixels[124-y:124+y, x-3:x+3] = color if offset else (255, 188, 96)
    frame = av.VideoFrame.from_ndarray(pixels, format="rgb24")
    frame.pts, frame.time_base = index, Fraction(1, FPS)
    return frame


def encode(src, dest):
    if not src.is_file() or src.is_symlink() or src.suffix != ".pcm" or dest.suffix != ".mp4":
        raise ValueError("Supply a regular .pcm fixture and a new .mp4 destination")
    if not 0 < src.stat().st_size <= 2 * RATE * 1800 or src.stat().st_size % 2:
        raise ValueError("Expected whole 16-bit samples, duration up to 30 minutes")
    samples = np.fromfile(src, dtype="<i2").astype("f") / 32768
    step = RATE // FPS
    power = np.pad(samples**2, (0, -len(samples) % step)).reshape(-1, step)
    rms = np.sqrt(np.mean(power, axis=1))
    heights = 2 + np.rint(72 * np.clip(np.sqrt(5 * rms), 0, 1)).astype(int)
    with dest.open("xb") as output, av.open(output, mode="w", format="mp4") as out:
        video = out.add_stream("libx264", rate=FPS)
        video.codec_context.width, video.codec_context.height = WIDTH, HEIGHT
        video.codec_context.pix_fmt = "yuv420p"
        video.codec_context.options = {"preset": "veryfast", "crf": "22"}
        audio = out.add_stream("aac", rate=RATE)
        audio.codec_context.layout = "mono"
        audio.codec_context.bit_rate = 48000
        for index, start in enumerate(range(0, len(samples), step)):
            data = samples[start:start+step]
            frame = av.AudioFrame.from_ndarray(data[None, :], format="fltp", layout="mono")
            frame.sample_rate, frame.pts, frame.time_base = RATE, start, Fraction(1, RATE)
            out.mux(audio.encode(frame))
            out.mux(video.encode(meter(heights, index)))
        out.mux(video.encode(None))
        out.mux(audio.encode(None))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pcm", type=Path)
    parser.add_argument("video", type=Path)
    args = parser.parse_args()
    encode(args.pcm, args.video)
