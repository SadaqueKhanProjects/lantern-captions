"""Local macOS voice fixtures. Iterate fixtures() to synthesize without playback."""
import math
import random
import re
import subprocess
import tempfile
import wave
from pathlib import Path

import numpy as np


REGULAR = [
    ("Samantha", "en_US", "Did you call Maya this morning?", "No, I couldn't find her number."),
    ("Daniel", "en_GB", "Where did you leave the keys?", "They're on the table by the window."),
    ("Karen", "en_AU", "Does the train leave at seven?", "No, it leaves at seven thirty."),
    ("Moira", "en_IE", "I thought you bought the tickets.", "I only booked them, I haven't paid yet."),
    ("Rishi", "en_IN", "Are we meeting at the bank?", "Let's meet outside the station instead."),
    ("Tessa", "en_ZA", "How much was the blue jacket?", "It was twenty pounds cheaper than the red one."),
    ("Kate (Enhanced)", "en_GB", "Is Leo still waiting downstairs?", "He left ten minutes ago."),
    ("Samantha", "en_US", "I can't hear what she's saying.", "Could you turn the music down a little?"),
]


HARDER = [
    ("Samantha", "en_US", "Did you pay the full fare to get to the fair?",
     "No, the bus fare was half price on Sunday."),
    ("Daniel", "en_GB", "I can hear the brakes squeaking when you stop.",
     "Let's take a break and check the brakes before we leave."),
    ("Karen", "en_AU", "Which aisle has the flour for the cake?",
     "The flour's in aisle four, right by the flowers."),
    ("Moira", "en_IE", "You said you'd meet me at the bank by eight.",
     "I meant the river bank, not the bank on Main Street."),
    ("Rishi", "en_IN", "Will the new train pass work on the airport express?",
     "It won't work on the express unless you pay an extra five pounds."),
    ("Tessa", "en_ZA", "Has anyone seen the spare key to the blue van?",
     "I haven't seen the key since Ben took the van to the garage."),
    ("Kate (Enhanced)", "en_GB", "Do we need two more chairs or two more tables?",
     "We need two chairs too, but we don't need any more tables."),
    ("Samantha", "en_US", "Did you write the right address on the box?",
     "I wrote the right street but I didn't write the apartment number."),
    ("Moira", "en_IE", "Is that the same pair of shoes you wore last night?",
     "It can't be, I left that pair at my sister's house."),
    ("Rishi", "en_IN", "Did Nina book a flight for Thursday the thirteenth?",
     "She booked it for Friday the fourteenth, not Thursday."),
    ("Daniel", "en_GB", "If the last train to Manchester leaves before we get to the station, we'll need to find somewhere nearby to spend the night.",
     "Don't worry, the last train isn't due until eleven fifteen."),
    ("Karen", "en_AU", "Why haven't you sent me the new meeting time?",
     "I sent the new time to everyone in the office this morning, but I didn't realise you were still using your old email address."),
]


def add_noise(data, index):
    """12 dB RMS SNR over the whole clip. Indices start at 1 within HARDER."""
    speech = np.frombuffer(data, dtype="<i2").astype(np.float64)
    rng = random.Random(17000 + index)
    low, high = (1 - math.exp(-2 * math.pi * hz / 16000) for hz in (180, 3400))
    baseline = band = 0.0
    noise = np.empty_like(speech)
    for i in range(len(noise)):
        sample = rng.gauss(0.0, 1.0)
        baseline += low * (sample - baseline)
        band += high * (sample - baseline - band)
        noise[i] = band
    mixed = speech + noise * (np.linalg.norm(speech) / np.linalg.norm(noise) * 10 ** (-12 / 20))
    mixed *= min(1, 32760 / np.max(np.abs(mixed)))
    return np.rint(mixed).astype("<i2").tobytes()


def render(voice, rate, text):
    with tempfile.TemporaryDirectory() as folder:
        aiff, wav = Path(folder) / "speech.aiff", Path(folder) / "speech.wav"
        subprocess.run(["say", "-v", voice, "-r", str(rate), "-o", aiff, text],
                       check=True, timeout=30)
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff, wav],
                       check=True, timeout=30)
        with wave.open(str(wav)) as f:
            if (f.getnchannels(), f.getsampwidth(), f.getframerate()) != (1, 2, 16000):
                raise ValueError(f"Unexpected PCM format for {voice}")
            data = f.readframes(f.getnframes())
    samples = np.frombuffer(data, dtype="<i2")
    if len(samples) < 8000 or np.count_nonzero(np.abs(samples) > 200) < 1000:
        raise ValueError(f"{voice} produced no usable audio at {rate} wpm")
    return data


def fixtures():
    """Yield (reference, voice, rate, PCM bytes, first line of pair) for 40 turns."""
    voices = subprocess.check_output(["say", "-v", "?"], text=True)
    installed = dict(re.findall(r"^(.+?)\s+(en_\w+)\s+#", voices, re.MULTILINE))
    for pairs, rates in [(REGULAR, (165, 220)), (HARDER, (195, 240))]:
        for pair, (voice, locale, first, second) in enumerate(pairs):
            if voice == "Kate (Enhanced)" and voice not in installed:
                voice = "Daniel"
            if installed.get(voice) != locale:
                raise ValueError(f"Missing local voice {voice} ({locale})")
            for turn, text in enumerate((first, second)):
                rate = rates[turn]
                data = render(voice, rate, text)
                index = 2 * pair + turn + 1
                if pairs is HARDER and index % 4 in (2, 3):
                    data = add_noise(data, index)
                yield text, voice, rate, data, turn == 0


def distance(reference, heard):
    """Count word insertions, deletions and substitutions."""
    costs = list(range(len(heard) + 1))
    for i, word in enumerate(reference):
        row = [i + 1]
        for j, actual in enumerate(heard):
            row.append(min(costs[j + 1] + 1, row[-1] + 1, costs[j] + (actual != word)))
        costs = row
    return costs[-1]


def evaluate(samples):
    from engine.worker import BATCH, RATE, Models, phrases

    def blocks(raw):
        for start in range(0, len(raw), 2 * BATCH):
            end = min(start + 2 * BATCH, len(raw))
            yield raw[start:end], end / (2 * RATE), end == len(raw)

    def words(text):
        return re.findall("[a-z0-9']+", text.lower())

    models = Models(Path("models"))
    edits = total = 0
    for reference, voice, rate, raw, first in samples:
        lines = []
        for phrase in phrases(blocks(raw), models.vad):
            # No playback clock. Score the full-quality path at every turn.
            caption = models.caption(phrase.samples, continuous=not first, can_refine=lambda: True)
            if caption:
                lines.append(caption["english"])
            first = False
        heard = " ".join(lines)
        errors = distance(words(reference), words(heard))
        edits += errors
        total += len(words(reference))
        print(f"{voice} {rate} wpm  {errors} edits  {reference}  →  {heard}", flush=True)
    print(f"{edits} edits across {total} reference words ({edits / total:.1%})")


if __name__ == "__main__":
    evaluate(fixtures())
