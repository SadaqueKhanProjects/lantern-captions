"""Local caption worker. stdin is signed 16-bit LE 16 kHz mono, stdout is JSONL."""
import argparse
from collections import deque
from dataclasses import dataclass
import json
import os
from pathlib import Path
import queue
import re
import select
import sys
import threading
from time import monotonic

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["ORT_DISABLE_TELEMETRY"] = "1"
os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"

# Keep native diagnostics (notably Intel MKL warnings written directly to
# descriptor 1) out of the app's JSON stream, even during model imports.
events = sys.stdout
if __name__ == "__main__":
    events = os.fdopen(os.dup(sys.stdout.fileno()), "w", encoding="utf-8")
    os.dup2(sys.stderr.fileno(), sys.stdout.fileno())

# The macOS bundle starts isolated Python without global site-packages.
if __name__ == "__main__" and sys.flags.no_site:
    sys.path.append(str(Path(__file__).parent / "packages"))

import numpy as np
from pypinyin import Style, lazy_pinyin

RATE = 16000
FRAME = 512  # Silero evaluates 32 ms per frame
BATCH = 4 * FRAME


def emit(event, **fields):
    print(json.dumps(dict(type=event, **fields), ensure_ascii=False), file=events, flush=True)


def to_pinyin(chinese):
    syllables = lazy_pinyin(chinese, style=Style.TONE)
    # In these words 儿 modifies the preceding syllable. Keep separate
    # readings such as 女儿 (daughter) and 儿童 (children) intact.
    for match in reversed(list(re.finditer("哪儿|这儿|那儿|一会儿", chinese))):
        # pypinyin groups adjacent ASCII characters, so count output tokens.
        index = len(lazy_pinyin(chinese[:match.end()])) - 1
        if 0 < index < len(syllables) and syllables[index] in ("ér", "er"):
            syllables[index - 1] += "r"
            syllables.pop(index)
    text = " ".join(" ".join(syllables).split())
    text = re.sub(r" +([,.?!:;，。！？：；、”》）])", r"\1", text)
    text = re.sub(r"([“《（]) +", r"\1", text)
    return text[:1].upper() + text[1:]


def join_tokens(tokens):
    # Argos uses SentencePiece boundary markers, including on vocabulary
    # entries that don't round-trip through the source tokenizer.
    text = "".join(tokens).replace("▁", " ").strip()
    text = re.sub(r"(?<=[一-鿿]) +(?=[一-鿿])", "", text)
    text = re.sub(r" +([,.?!:;，。！？：；、])", r"\1", text)
    if re.search("[一-鿿]", text):
        text = re.sub(r"\.(?![0-9])", "。", text)
        text = re.sub(r",(?![0-9])", "，", text)
        text = text.translate(str.maketrans("?!", "？！"))
    return text


@dataclass
class Phrase:
    samples: np.ndarray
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
        if trailing >= (10 if n < 44 else 5):
            return self.cut(n - 3)

        if n >= 112:
            # Continuous speech: favor a soft word boundary within the last
            # second. Carry every sample after the cut into the next phrase.
            energy = [np.dot(x, x) for x, _, _ in self.frames]
            split = min(range(80, n), key=lambda i: energy[i - 1] + energy[i])
            return self.cut(split)
        return None

    def cut(self, count):
        block = [self.frames.popleft() for _ in range(count)]
        voiced = [t for _, speech, t in block if speech]
        if len(voiced) < 5:
            return None
        return Phrase(np.concatenate([x for x, _, _ in block]), voiced[-1])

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
            probabilities = vad(context).reshape(-1)[-frames:]
            for i, probability in enumerate(probabilities):
                frame = padded[i * FRAME:(i + 1) * FRAME]
                timestamp = ended - max(0, len(samples) - (i + 1) * FRAME) / RATE
                if phrase := segmenter.push(frame, probability, timestamp):
                    yield phrase
        if boundary:
            if phrase := segmenter.finish():
                yield phrase
            history = np.empty(0, dtype=np.float32)


def translate(english, tokenizer, translator):
    # The model expects one sentence per input and can omit a following
    # sentence in the same phrase. Keep titles like "Mr. Li" together.
    sentences = re.split(r"(?<!Mr\.)(?<!Ms\.)(?<!Dr\.)(?<!Mrs\.)(?<=[.!?])\s+(?=[A-Z])", english)
    tokens = [tokenizer.encode(sentence, out_type=str) for sentence in sentences]
    results = translator.translate_batch(tokens, beam_size=2, max_decoding_length=96, no_repeat_ngram_size=5)
    # Short, isolated greetings often trigger invented follow-up questions.
    greetings = {"hi": "你好", "hello": "你好", "good morning": "早上好",
                 "good afternoon": "下午好", "good evening": "晚上好", "good night": "晚安"}
    parts = []
    for sentence, result in zip(sentences, results):
        greeting = greetings.get(sentence.lower().rstrip(".!"))
        text = greeting if greeting else join_tokens(result.hypotheses[0])
        if text and text[-1] not in "。！？.!?" and (len(sentences) > 1 or greeting):
            text += "！" if sentence.endswith("!") else "。"
        parts.append(text)
    return "".join(parts)


class Models:
    def __init__(self, root):
        import onnxruntime
        onnxruntime.disable_telemetry_events()

        import ctranslate2
        import sentencepiece
        from faster_whisper import WhisperModel
        from faster_whisper.vad import get_vad_model

        self.vad = get_vad_model()
        speech = root / "whisper"
        if not (speech / "tokenizer.json").is_file():
            raise FileNotFoundError("Missing local speech tokenizer")
        self.whisper = WhisperModel(
            str(speech), device="cpu", compute_type="int8",
            cpu_threads=4, local_files_only=True,
        )
        translation = root / "translate"
        self.translator = ctranslate2.Translator(
            str(translation / "model"), device="cpu", compute_type="int8", intra_threads=3,
        )
        self.tokenizer = sentencepiece.SentencePieceProcessor(
            model_file=str(translation / "sentencepiece.model")
        )

    def caption(self, audio):
        segments, _ = self.whisper.transcribe(
            audio, language="en", beam_size=1, temperature=0,
            condition_on_previous_text=False, without_timestamps=True,
            max_new_tokens=48, no_repeat_ngram_size=4,
        )
        english = " ".join(
            part.text.strip() for part in segments
            if part.avg_logprob > -1.2 and part.no_speech_prob < 0.75
        ).strip()
        if not english or not any(c.isalnum() for c in english):
            return None

        chinese = translate(english, self.tokenizer, self.translator)
        if not chinese:
            return None
        return dict(english=english, chinese=chinese, pinyin=to_pinyin(chinese))


def feed(source, pending, eof):
    """Keep reading the pipe during inference. Drop stale work under overload."""
    try:
        for phrase in source:
            if eof.is_set():
                # No more playback to keep up with. Wait for a free slot
                # instead of evicting another buffered phrase at shutdown.
                pending.put((phrase, False))
                continue
            try:
                pending.put_nowait((phrase, False))
            except queue.Full:
                try:
                    pending.get_nowait()
                    dropped = True
                except queue.Empty:
                    dropped = False  # consumer just made room
                pending.put_nowait((phrase, dropped))
    except Exception as error:
        pending.put(error)
    finally:
        pending.put(None)


def run(models, fd):
    pending = queue.Queue(maxsize=2)
    eof = threading.Event()
    source = phrases(pcm_blocks(fd, eof), models.vad)
    threading.Thread(target=feed, args=(source, pending, eof), daemon=True).start()
    emit("ready")
    last_warning = -float("inf")
    while (item := pending.get()) is not None:
        if isinstance(item, Exception):
            raise item
        phrase, dropped = item
        now = monotonic()
        stale = now - phrase.ended > 2.5 and not eof.is_set()
        if (dropped or stale) and now - last_warning > 5:
            emit("warning", message="Skipped older audio to catch up with playback.")
            last_warning = now
        if stale:
            continue
        caption = models.caption(phrase.samples)
        if caption:
            emit("caption", **caption, lagMs=round((monotonic() - phrase.ended) * 1000))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--models", type=Path, required=True)
    args = parser.parse_args()
    try:
        models = Models(args.models)
    except Exception:
        emit("error", message="Could not load the local language models. Run setup again.")
        sys.exit(1)
    try:
        run(models, sys.stdin.fileno())
    except BrokenPipeError:
        sys.exit(0)
    except Exception:
        emit("error", message="Caption processing stopped. Please restart listening.")
        sys.exit(1)
