"""Turn 16 kHz PCM into speech phrases. Times are monotonic seconds from the input pipe."""
from collections import deque
from dataclasses import dataclass
from itertools import islice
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

    MAX_FRAMES = 136  # 4.35 seconds
    FIRST_CUT = 94    # search for a soft boundary after 3 seconds
    PAUSE_FRAMES = 3  # 96 ms of non-speech
    LEVEL_FRAMES = 16  # compare with the preceding half-second

    def __init__(self):
        self.frames = deque()
        self.trailing_silence = 0

    def push(self, frame, probability, ended):
        speech = probability >= 0.45
        self.frames.append((frame, speech, ended))
        self.trailing_silence = 0 if speech else self.trailing_silence + 1
        n = len(self.frames)
        if self.trailing_silence == n:
            if n > 6:
                self.frames.popleft()
                self.trailing_silence -= 1
            return None

        # Preserve context across short hesitations. After ~1.4s, take even
        # a short breath as a cue to deliver the caption.
        if self.trailing_silence >= (10 if n < 44 else 7):
            return self.cut(n - 3)

        # On sustained speech the full search window can hold a clear
        # pause for over a second. Accept a short, deep gap once there
        # is enough context. Leave the last quiet frame as a lead-in.
        if (self.FIRST_CUT + self.PAUSE_FRAMES - 1 <= n < self.MAX_FRAMES
                and self.trailing_silence == self.PAUSE_FRAMES and self._deep_pause()):
            return self.cut(n - 1)

        if n >= self.MAX_FRAMES:
            # Score only the two frames straddling each possible cut. Include
            # the frame before FIRST_CUT and prefer the earliest equal minimum.
            start = self.FIRST_CUT - 1
            energy = [np.dot(x, x) for x, _, _ in islice(self.frames, start, None)]
            split = min(range(1, len(energy)), key=lambda i: energy[i - 1] + energy[i])
            return self.cut(start + split)
        return None

    def _deep_pause(self):
        """All three quiet frames must be 20 dB below the preceding mean power."""
        # Compare relative power so the decision is independent of volume.
        # Only pay for these dot products after the voice detector sees a gap.
        split = len(self.frames) - self.PAUSE_FRAMES
        recent = islice(self.frames, split - self.LEVEL_FRAMES, split)
        pause = islice(self.frames, split, None)
        level = sum(np.dot(x, x) for x, _, _ in recent) / self.LEVEL_FRAMES
        return max(np.dot(x, x) for x, _, _ in pause) < 0.01 * level

    def cut(self, count):
        block = [self.frames.popleft() for _ in range(count)]
        # Pause cuts keep one or three quiet frames. A forced cut can keep speech.
        self.trailing_silence = min(self.trailing_silence, len(self.frames))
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
            missing = frames * FRAME - len(samples)
            padded = np.pad(samples, (0, missing)) if missing else samples
            context = np.concatenate((history, padded))
            # The pinned Silero wrapper mutates the last 64 samples of its input.
            history = context[-32 * FRAME:].copy()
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


def speech_features(whisper, audio):
    """Compute the log-Mel features once, even if detection needs two window sizes."""
    # Add real context at both edges before the FFT. A zero in log-Mel
    # space is much louder than silence and can sound like a new onset.
    padded = np.pad(lift_quiet_speech(audio), (RATE // 5, RATE // 10))
    return whisper.feature_extractor(padded)


def pad_features(features, frames):
    """Extend the encoder window with silence, preserving the entire phrase."""
    # Whisper clips at 8 log units below the peak, then scales by 1/4.
    floor = max(-1.5, float(features.max()) - 2.0)
    return np.pad(features, ((0, 0), (0, max(0, frames - features.shape[-1]))),
                  constant_values=floor)
