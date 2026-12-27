"""Turn 16 kHz PCM into speech phrases. Times are monotonic seconds from the input pipe."""
from collections import deque
from dataclasses import dataclass
import os
import select
from time import monotonic

import numpy as np

RATE = 16000
FRAME = 512  # Silero evaluates 32 ms per frame
BATCH = 4 * FRAME


@dataclass
class Phrase:
    samples: np.ndarray
    started: float
    ended: float


class Segmenter:
    """Keep a short lead-in and close each phrase at a pause or a quiet cut."""

    def __init__(self):
        self.frames = deque()

    def push(self, frame, probability, ended):
        self.frames.append((frame, probability >= 0.45, ended))
        n = len(self.frames)
        voiced = [i for i, (_, speech, _) in enumerate(self.frames) if speech]
        if not voiced:
            if n > 6:
                self.frames.popleft()
            return None

        # Preserve context across short hesitations. After ~1.4s, take even
        # a short breath as a cue to deliver the caption.
        trailing = n - 1 - voiced[-1]
        if trailing >= (10 if n < 44 else 7):
            return self.cut(n - 3)

        if n >= 136:
            # Continuous speech: favor a soft word boundary within the last
            # 1.35 seconds. Carry every sample after the cut into the next phrase.
            energy = [np.dot(x, x) for x, _, _ in self.frames]
            split = min(range(94, n), key=lambda i: energy[i - 1] + energy[i])
            return self.cut(split)
        return None

    def cut(self, count):
        block = [self.frames.popleft() for _ in range(count)]
        voiced = [t for _, speech, t in block if speech]
        if len(voiced) < 5:
            return None
        return Phrase(np.concatenate([x for x, _, _ in block]), voiced[0] - FRAME / RATE, voiced[-1])

    def finish(self):
        return self.cut(len(self.frames))


def pcm_blocks(fd, eof):
    """Yield complete blocks or a boundary on an idle pipe, including on EOF."""
    pending = bytearray()
    last_read = None
    while True:
        if last_read is not None and not select.select([fd], [], [], 0.32)[0]:
            yield bytes(pending), last_read, True
            pending.clear()
            last_read = None
        data = os.read(fd, 2 * BATCH - len(pending))
        if not data:
            # Stop closes the pipe. Signal before yielding the final block so
            # its caption cannot race the live playback age check.
            eof.set()
            if last_read is not None:
                yield bytes(pending), last_read, True
            return
        last_read = monotonic()
        pending.extend(data)
        if len(pending) == 2 * BATCH:
            yield bytes(pending), last_read, False
            pending.clear()


def lift_quiet_speech(audio):
    """Add bounded headroom to quiet dialogue without amplifying digital silence."""
    peak = float(np.max(np.abs(audio)))
    if 0.002 <= peak < 0.35:
        return audio * min(12.0, 0.35 / peak)
    return audio


def phrases(blocks, vad):
    segmenter = Segmenter()
    history = np.empty(0, dtype=np.float32)
    for data, ended, boundary in blocks:
        if data:
            samples = np.frombuffer(data, dtype="<i2").astype(np.float32) / 32768
            frames = (len(samples) + FRAME - 1) // FRAME
            padded = np.pad(samples, (0, frames * FRAME - len(samples)))
            context = np.concatenate((history, padded))
            history = context[-32 * FRAME:].copy()
            # The pinned Silero wrapper mutates the last 64 samples of its input.
            probabilities = vad(lift_quiet_speech(context)).reshape(-1)[-frames:]
            for i, probability in enumerate(probabilities):
                frame = padded[i * FRAME:(i + 1) * FRAME]
                timestamp = ended - max(0, len(samples) - (i + 1) * FRAME) / RATE
                if phrase := segmenter.push(frame, probability, timestamp):
                    yield phrase
        if boundary:
            if phrase := segmenter.finish():
                yield phrase
            history = np.empty(0, dtype=np.float32)


def speech_features(whisper, audio, frames):
    """Match Whisper's log-Mel silence without running an FFT over empty frames."""
    # Add real context at both edges before the FFT. A zero in log-Mel
    # space is much louder than silence and can sound like a new onset.
    padded = np.pad(lift_quiet_speech(audio), (RATE // 5, RATE // 10))
    features = whisper.feature_extractor(padded)
    # Whisper clips at 8 log units below the peak, then scales by 1/4.
    floor = max(-1.5, float(features.max()) - 2.0)
    return np.pad(features, ((0, 0), (0, max(0, frames - features.shape[-1]))),
                  constant_values=floor)
