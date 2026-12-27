"""Local caption worker. stdin is signed 16-bit LE 16 kHz mono, stdout is JSONL."""
import argparse
from collections import deque
from dataclasses import dataclass, field
import json
import math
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
# The two speech models and translators take turns. Let idle OpenMP
# workers yield their cores to the next model and to the video player.
os.environ.setdefault("OMP_WAIT_POLICY", "PASSIVE")
os.environ.setdefault("KMP_BLOCKTIME", "0")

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

if __package__:
    from .conversation import interpret
else:
    # Isolated app Python (-I) excludes the script directory.
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from conversation import interpret

RATE = 16000
FRAME = 512  # Silero evaluates 32 ms per frame
BATCH = 4 * FRAME
REFINE_LAG = 1.4
MAX_LAG = 2.5
CONTEXT_GAP = 2.0


def emit(event, **fields):
    print(json.dumps(dict(type=event, **fields), ensure_ascii=False), file=events, flush=True)


def to_pinyin(chinese):
    syllables = lazy_pinyin(chinese, style=Style.TONE)
    # Modal 得 in "I have to go" differs from 得到 (obtain) and 说得好.
    for match in re.finditer(r"(?:我|你|您|他|她|咱)们?得(?=走|去|赶|先|等|回|跟|做|问|说|想|找|看|睡|吃)", chinese):
        index = len(lazy_pinyin(chinese[:match.end()])) - 1
        if 0 <= index < len(syllables) and syllables[index] == "dé":
            syllables[index] = "děi"
    for match in re.finditer(r"[贵跑做讲说唱学写听吃忙累下]得(?=太|很|好|快|慢|真|要命|不错|清楚)", chinese):
        index = len(lazy_pinyin(chinese[:match.end()])) - 1
        if 0 <= index < len(syllables) and syllables[index] == "dé":
            syllables[index] = "de"
    # In these words 儿 modifies the preceding syllable. Keep separate
    # readings such as 女儿 (daughter) and 儿童 (children) intact.
    for match in reversed(list(re.finditer("哪儿|这儿|那儿|一会儿|事儿|点儿", chinese))):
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
        text = re.sub(r"([？！])。+", r"\1", text)
    return text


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


def spoken_rendering(sentence, result):
    """Prefer intact, conversational model alternatives when their scores are close."""
    repeated_source = re.search(r"\b(\w+(?: \w+){1,5})\b[\s,.!?]+\1\b", sentence, re.I)

    def rank(pair):
        text, score = pair
        # Avoid broken output and formal written variants in conversational subtitles.
        damaged = not text or "<unk>" in text or not re.search("[一-鿿]", text)
        formal = re.search("阁下|贵方|本人认为|吾乃|汝|亦非|故而|兹|在此声明|请勿", text)
        loop = not repeated_source and re.search(r"([一-鿿]{4,})[，。？！、\s]+\1", text)
        return (not damaged, not loop, score - (0.15 if formal else 0))

    choices = [(join_tokens(tokens), score) for tokens, score in zip(result.hypotheses, result.scores)]
    text = max(choices, key=rank)[0].replace("<unk>", "…")
    if text and text[-1] not in "。！？.!?…」”":
        text += {"?": "？", "!": "！"}.get(sentence[-1], "。")
    return text


# These idioms often occur inside a longer sentence. Keep its subject, tense,
# modifiers and object for the model. Never change the verbatim English caption.
_IDIOMS = [
    (re.compile(r"\b(am|is|are|was|were|be|been|felt|'s|'m|'re) (?:over the moon|on cloud nine)"
                r"(?= (?:when|about|that|because|after)\b)", re.I), r"\1 extremely happy"),
    (re.compile(r"\b(spill|spills|spilled|spilt|spilling) the beans(?= about\b)", re.I),
     lambda m: {"spill": "reveal", "spills": "reveals", "spilling": "revealing"}.get(
         m[1].lower(), "revealed") + " the secret"),
    (re.compile(r"\b(?:cost|costs) an arm and a leg\b", re.I),
     lambda m: m[0].split()[0] + " a fortune"),
    (re.compile(r"\b(?:give|lend) (me|us|them|him|her) a hand with\b", re.I), r"help \1 with"),
    (re.compile(r"\b(to|should|let's|gonna|better) hit the (?:sack|hay)(?=[.!?,]|$)", re.I), r"\1 go to bed"),
]


def model_input(sentence):
    text = sentence.replace("’", "'")
    for pattern, meaning in _IDIOMS:
        text = pattern.sub(meaning, text)
    return text


def translate(english, tokenizer, translator, previous="", *, refine=True):
    # Keep titles like "Mr. Li" together. Translate each sentence once, batching
    # only sentences that still need the model, in the original speech order.
    sentences = re.split(r"""(?<!Mr\.)(?<!Ms\.)(?<!Dr\.)(?<!Mrs\.)(?<=[.!?])\s+(?=["“']?[A-Z0-9])""", english)
    readings = []
    remaining = []
    for sentence in sentences:
        reading = interpret(sentence, previous)
        if reading is None and ", " in sentence:
            # Whisper sometimes joins two complete short lines with a comma.
            # Avoid splitting an ordinary sentence or losing part of an idiom.
            first, second = sentence.split(", ", 1)
            left = interpret(first, previous)
            right = interpret(second, first) if left else None
            if left and right:
                reading = left[0] + right[0], left[1] + " " + right[1]
        readings.append(reading)
        if reading is None:
            remaining.append(tokenizer.encode(model_input(sentence), out_type=str))
        previous = sentence

    if not remaining:
        return "".join(zh for zh, _ in readings), " ".join(gloss for _, gloss in readings)

    width = 3 if refine else 2
    results = iter(translator.translate_batch(
        remaining, beam_size=width, num_hypotheses=width, return_scores=True,
        max_decoding_length=96, no_repeat_ngram_size=5,
    ))
    parts = [reading[0] if reading else spoken_rendering(sentence, next(results))
             for sentence, reading in zip(sentences, readings)]
    # A partial explanation can teach the wrong meaning for a whole caption.
    # Swift derives a word-order gloss from the full Mandarin line in this case.
    return "".join(parts), None


@dataclass(frozen=True)
class Reading:
    text: str
    score: float
    clear_speech: bool = True

    def words(self):
        return re.findall(r"\d+(?:[.,:]\d+)*|\w+(?:'\w+)*|[£$€%+-]", self.text.replace("’", "'"))


@dataclass
class RecognitionTrace:
    """One caption's unprompted hypotheses. Never retained on a model."""

    scores: dict = field(default_factory=dict)
    readings: list = field(default_factory=list)
    transducer_text: str | None = None

    def fields(self, language, english, recognizer):
        first = self.readings[0].text if self.readings else None
        # Retain the source before restoring Korean punctuation or simplifying Hanzi.
        source = english if language == "en" else self.transducer_text or first
        others = dict.fromkeys(r.text for r in self.readings if r.text != source)
        result = dict(sourceText=source, recognizer=recognizer, alternatives=list(others)[:2],
                      contextAdjusted=first is not None and first != source)
        # Detector scores are for language identification, not word accuracy.
        for token, key in (("<|en|>", "englishScore"), ("<|ko|>", "koreanScore"), ("<|zh|>", "chineseScore")):
            score = self.scores.get(token)
            if score is not None and math.isfinite(score):
                result[key] = float(score)
        return result


PROTECTED = set("""
    yes no not never none neither nor nobody nothing nowhere cannot without hardly
    zero one two three four five six seven eight nine ten eleven twelve thirteen
    fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty
    fifty sixty seventy eighty ninety hundred thousand million billion
    first second third fourth fifth sixth seventh eighth ninth tenth
""".split())


def close_alternatives(readings, previous):
    """Allow only a small word substitution among near-ties from the same audio."""
    best = readings[0]
    original = best.words()
    if len(original) < 3 or best.score < -0.65 or not best.clear_speech:
        return
    prompt = " " + " ".join(previous.words()).casefold() + " "
    for other in readings[1:]:
        if other.score < best.score - 0.12 or other.score < -0.65:
            continue
        words = other.words()
        if len(words) != len(original) or " " + " ".join(words).casefold() + " " in prompt:
            continue
        if words[0].casefold() != original[0].casefold():
            continue
        edits = [(a, b) for a, b in zip(original, words) if a.lower() != b.lower()]
        if len(edits) != 1:
            continue
        a, b = edits[0]
        # Protect quantities, negation and apparent proper names.
        if any(not w.isalpha() or not w.islower() or w in PROTECTED for w in (a, b)):
            continue
        yield other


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


class SpeechDecoder:
    """Decode a short window, sharing encoded features across hypotheses."""

    def __init__(self, whisper, language="en"):
        from faster_whisper.tokenizer import Tokenizer
        from faster_whisper.transcribe import get_suppressed_tokens

        self.whisper = whisper
        self.tokens = Tokenizer(whisper.hf_tokenizer, multilingual=whisper.model.is_multilingual,
                                language=language, task="transcribe")
        self.suppressed = get_suppressed_tokens(self.tokens, [-1])
        self.previous = None

    def decode(self, encoded, width, previous=None):
        context = self.tokens.encode(" " + previous.text)[-32:] if previous else []
        prompt = self.whisper.get_prompt(self.tokens, context, without_timestamps=True)
        result = self.whisper.model.generate(
            encoded, [prompt], beam_size=width, num_hypotheses=width,
            max_length=len(prompt) + 48, no_repeat_ngram_size=4,
            suppress_tokens=self.suppressed, return_scores=True, return_no_speech_prob=True,
        )[0]
        readings = []
        for ids, score in zip(result.sequences_ids, result.scores):
            # Same length normalization and silence gates as faster-whisper.
            average = score * len(ids) / (len(ids) + 1)
            if average <= -1.2 or result.no_speech_prob >= 0.75:
                continue
            if average <= -1.0 and result.no_speech_prob > 0.6:
                continue
            text = self.tokens.decode(ids).strip()
            if any(c.isalnum() for c in text):
                readings.append(Reading(text, average, result.no_speech_prob < 0.5))
        return readings

    def encode_english(self, audio):
        # Shorter padding encouraged repeated English sentences in MP4
        # tests. Keep the same input even when reducing the beam under load.
        return self.whisper.encode(speech_features(self.whisper, audio, 1200))

    def recognize(self, audio, continuous, can_refine, *, trace=None):
        previous = self.previous if continuous else None
        self.previous = None
        encoded = self.encode_english(audio)
        # Beam search improves the first reading even when a session has just begun.
        readings = self.decode(encoded, 3 if can_refine() else 1)
        if trace is not None:
            trace.readings = readings
        if not readings:
            return None
        best = readings[0]
        if previous and len(audio) >= RATE * 0.6:
            alternatives = list(close_alternatives(readings, previous))
            if alternatives and can_refine():
                # Prompted scores use a different prior. Check agreement only.
                try:
                    check = self.decode(encoded, 2, previous)
                except (RuntimeError, ValueError):
                    return best.text
                if check and check[0].clear_speech and check[0].score >= -0.5:
                    for other in alternatives:
                        if other.text.casefold() == check[0].text.casefold():
                            return other.text  # Don't propagate a correction into the next prompt.
        if best.clear_speech and best.score >= -0.35 and len(best.words()) >= 3:
            self.previous = best
        return best.text


HANGUL = re.compile(r"[\u1100-\u11ff\u3130-\u318f\uac00-\ud7af]")
HAN = re.compile(r"[\u3400-\u4dbf\u4e00-\u9fff]")


def input_language(scores, previous, seconds):
    """Decide afresh for every phrase, with a tie-break for short replies."""
    def probability(language):
        value = scores.get(f"<|{language}|>", 0)
        return value if math.isfinite(value) else 0

    english = probability("en")
    winner = max(("ko", "zh"), key=probability)
    strongest = probability(winner)
    # A word ending split off by the segmenter can narrowly favour the
    # other language. Keep the preceding language only for a weak near-tie.
    if (previous in ("ko", "zh") and seconds < 0.75 and english < 0.55
            and 0.12 <= strongest < 0.5 and strongest <= 1.5 * probability(previous)):
        return previous
    if strongest >= 0.5 or (strongest >= 0.12 and strongest > 2 * english):
        return winner
    if previous in ("ko", "zh") and seconds < 1.25 and english < 0.55 and probability(previous) >= 0.02:
        return previous
    return "en"


class KoreanSpeech:
    """Translate Korean speech via English for the Mandarin study line."""

    def __init__(self, whisper, tokenizer, translator):
        self.decoder = SpeechDecoder(whisper, language="ko")
        self.tokenizer = tokenizer
        self.translator = translator

    def to_english(self, encoded, can_refine, *, trace=None):
        readings = self.decoder.decode(encoded, 3 if can_refine() else 1)
        if trace is not None:
            trace.readings = readings
        if not readings or not HANGUL.search(readings[0].text):
            return None
        text = readings[0].text
        # Polite offers and suggestions can lose the question mark at a cut.
        if text.rstrip(".").endswith(("시겠어요", "실래요", "까요", "습니까")):
            text = text.rstrip(".") + "?"
        # The converted Marian model expects an explicit end-of-source token.
        source = self.tokenizer.encode(text, out_type=str) + ["</s>"]
        width = 3 if can_refine() else 1
        result = self.translator.translate_batch(
            [source], beam_size=width, num_hypotheses=width, max_decoding_length=64,
            no_repeat_ngram_size=5,
        )[0]
        for pieces in result.hypotheses:
            line = "".join(pieces).replace("▁", " ").strip()
            if line and "<unk>" not in line and not HANGUL.search(line) and re.search(r"[A-Za-z0-9]", line):
                return line
        return None


class MandarinSpeech:
    """Keep the speaker's words for study. Only the English gloss is translated."""

    def __init__(self, whisper, model, tokenizer, translator):
        from sherpa_onnx import OnlineRecognizer
        from opencc import OpenCC
        self.recognizer = OnlineRecognizer.from_transducer(
            encoder=str(model / "encoder.int8.onnx"), decoder=str(model / "decoder.onnx"),
            joiner=str(model / "joiner.int8.onnx"), tokens=str(model / "tokens.txt"),
            num_threads=2, decoding_method="modified_beam_search", max_active_paths=4,
            enable_endpoint_detection=False,
        )
        # Feed the model its final two decoding windows immediately, without
        # waiting for more playback or carrying audio into another language.
        self.tail = np.zeros(round(2.2 * RATE), dtype=np.float32)
        self.decoder = SpeechDecoder(whisper, language="zh")
        self.simplify = OpenCC("t2s")
        self.tokenizer = tokenizer
        self.translator = translator

    def read(self, audio, encoded, can_refine, finishing, trace):
        if can_refine() or finishing():
            stream = self.recognizer.create_stream()
            stream.accept_waveform(RATE, lift_quiet_speech(audio))
            stream.accept_waveform(RATE, self.tail)
            stream.input_finished()
            while self.recognizer.is_ready(stream):
                self.recognizer.decode_stream(stream)
            raw = self.recognizer.get_result(stream)
            trace.transducer_text = raw
        else:
            # Under backlog reuse the language detector's existing encoding.
            trace.readings = self.decoder.decode(encoded, 1)
            if not trace.readings:
                return None
            raw = trace.readings[0].text
        if not HAN.search(raw) or HANGUL.search(raw):
            return None
        # Whisper can switch between Traditional and Simplified across phrases.
        chinese = self.simplify.convert(raw)
        chinese = re.sub(r"(?<=[一-鿿]) +(?=[一-鿿])", "", chinese)
        # With a final question mark Argos can drop the verb in “想吃什么？”
        # The question word already carries the intent. Keep the study text intact.
        model_text = re.sub(r"(?<=[吃喝做]什么)[?？]$", "", chinese)
        source = self.tokenizer.encode(model_text, out_type=str)
        # Stop has no playback deadline. Greedy translation can drop the
        # action from the last question even with a complete transcription.
        width = 3 if can_refine() or finishing() else 1
        result = self.translator.translate_batch(
            [source], beam_size=width, num_hypotheses=width, max_decoding_length=80,
            no_repeat_ngram_size=5,
        )[0]
        for pieces in result.hypotheses:
            english = join_tokens(pieces)
            if ("<unk>" not in english and not HAN.search(english) and not HANGUL.search(english)
                    and re.search("[A-Za-z0-9]", english)):
                return chinese, english
        return None


class Models:
    def __init__(self, root):
        import onnxruntime
        onnxruntime.disable_telemetry_events()

        import ctranslate2
        import sentencepiece
        from faster_whisper import WhisperModel
        from faster_whisper.vad import get_vad_model

        self.vad = get_vad_model()

        def speech_model(folder):
            path = root / folder
            if not (path / "tokenizer.json").is_file():
                raise FileNotFoundError("Missing local speech tokenizer")
            return WhisperModel(str(path), device="cpu", compute_type="int8",
                                cpu_threads=4, local_files_only=True)

        self.speech = SpeechDecoder(speech_model("whisper"))
        # Share the language detector's encoder with Korean and both backlog decoders.
        self.multilingual = speech_model("multilingual")
        self.korean = KoreanSpeech(
            self.multilingual,
            sentencepiece.SentencePieceProcessor(model_file=str(root / "korean/source.spm")),
            ctranslate2.Translator(str(root / "korean"), device="cpu", compute_type="int8", intra_threads=1),
        )
        self.mandarin = MandarinSpeech(
            self.multilingual, root / "x-asr",
            sentencepiece.SentencePieceProcessor(model_file=str(root / "mandarin/sentencepiece.model")),
            ctranslate2.Translator(str(root / "mandarin/model"), device="cpu", compute_type="int8", intra_threads=2),
        )
        self.fast_english = SpeechDecoder(self.multilingual, language="en")
        self.language = None
        translation = root / "translate"
        self.translator = ctranslate2.Translator(
            str(translation / "model"), device="cpu", compute_type="int8", intra_threads=3,
        )
        self.tokenizer = sentencepiece.SentencePieceProcessor(
            model_file=str(translation / "sentencepiece.model")
        )

    def detect(self, audio, previous, *, trace=None, can_refine=lambda: False):
        whisper = self.multilingual
        encoded = whisper.encode(speech_features(whisper, audio, 800))
        scores = dict(whisper.model.detect_language(encoded)[0])
        seconds = len(audio) / RATE
        language = input_language(scores, previous, seconds)
        # Noise can skew the short window towards the wrong language. If
        # both have substantial support, check Whisper's full window with
        # silence padding. Never wait for more audio or retry under backlog.
        if (language in ("ko", "zh") and seconds >= 1.25
                and scores.get("<|ko|>", 0) >= 0.1 and scores.get("<|zh|>", 0) >= 0.1
                and can_refine()):
            full = whisper.encode(speech_features(whisper, audio, 3000))
            checked = dict(whisper.model.detect_language(full)[0])
            other = "zh" if language == "ko" else "ko"
            if checked.get(f"<|{other}|>", 0) > 0.5:
                language, encoded, scores = other, full, checked
        if trace is not None:
            trace.scores = scores
        return language, encoded

    def warm_up(self):
        # Initialize both encoders before the app starts sending live audio.
        silence = np.zeros(RATE // 4, dtype=np.float32)
        self.detect(silence, None)
        self.speech.encode_english(silence)

    def caption(self, audio, *, continuous, can_refine, finishing=lambda: False):
        prior = self.language if continuous else None
        trace = RecognitionTrace()
        language, encoded = self.detect(audio, prior, trace=trace, can_refine=can_refine)
        recognizer = "base.multilingual"
        self.language = None
        # A translated line must never bias the next English transcription.
        previous = self.speech.previous if prior == language == "en" else None
        if language == "zh":
            self.speech.previous = None
            reading = self.mandarin.read(audio, encoded, can_refine, finishing, trace)
            if not reading:
                return None
            chinese, english = reading
            if trace.transducer_text:
                recognizer = "x-asr.zh-en"
        elif language == "ko":
            self.speech.previous = None
            english = self.korean.to_english(encoded, can_refine, trace=trace)
            # A detached Korean sentence ending can translate as "All of
            # it." Keep the previous caption for this uncertain fragment.
            if (prior == "ko" and trace.readings and trace.readings[0].text.rstrip(".") == "다"
                    and len(audio) < 0.75 * RATE and trace.scores.get("<|ko|>", 0) < 0.5):
                return None
        elif not can_refine() and not finishing():
            # Reuse features only for a live backlog. Keep beam search on
            # this single pass, but never seed another prompt from it.
            # On Stop there is no playback to catch, so use base.en below.
            self.speech.previous = None
            readings = self.fast_english.decode(encoded, 3)
            trace.readings = readings
            english = readings[0].text if readings else None
            if english and (HANGUL.search(english) or HAN.search(english) or not re.search("[A-Za-z0-9]", english)):
                return None
        else:
            recognizer = "base.en"
            english = self.speech.recognize(audio, prior == "en", can_refine, trace=trace)
        if not english:
            return None

        literal = None
        if language != "zh":
            chinese, literal = translate(english, self.tokenizer, self.translator,
                                         previous.text if previous else "", refine=can_refine())
            if not chinese:
                self.speech.previous = None
                return None
        self.language = language
        return dict(english=english, chinese=chinese, pinyin=to_pinyin(chinese), literal=literal,
                    sourceLanguage=language, **trace.fields(language, english, recognizer))


def feed(source, pending, eof):
    """Keep reading the pipe during inference. Drop stale work under overload."""
    try:
        for index, phrase in enumerate(source):
            item = (index, phrase)
            if eof.is_set():
                # No more playback to keep up with. Wait for a free slot
                # instead of evicting another buffered phrase at shutdown.
                pending.put(item)
                continue
            try:
                pending.put_nowait(item)
            except queue.Full:
                try:
                    pending.get_nowait()
                except queue.Empty:
                    pass  # consumer just made room
                pending.put_nowait(item)
    except Exception as error:
        pending.put(error)
    finally:
        pending.put(None)


def live_phrases(pending, eof):
    """Combine adjacent queued speech under load without waiting for more audio."""
    buffered = None
    while True:
        item = buffered if buffered is not None else pending.get()
        buffered = None
        if item is None:
            return
        if isinstance(item, Exception):
            raise item
        first, phrase = item
        last = first
        now = monotonic()
        if not eof.is_set() and REFINE_LAG <= now - phrase.ended <= 4.5 and not pending.empty():
            # This is the queue's only consumer. Never wait to fill a batch.
            buffered = pending.get_nowait()
            if buffered is None:
                yield first, last, phrase, now
                return
            if not isinstance(buffered, Exception):
                index, following = buffered
                if (index == first + 1 and following.started - phrase.ended < 0.8
                        and len(phrase.samples) + len(following.samples) <= RATE * 4.5):
                    samples = np.concatenate((phrase.samples, following.samples))
                    phrase = Phrase(samples, phrase.started, following.ended)
                    last = index
                    buffered = None
        yield first, last, phrase, now


def run(models, fd):
    pending = queue.Queue(maxsize=2)
    eof = threading.Event()
    source = phrases(pcm_blocks(fd, eof), models.vad)
    threading.Thread(target=feed, args=(source, pending, eof), daemon=True).start()
    emit("ready")
    last_warning = -float("inf")
    expected = 0
    previous_end = None
    for index, last, phrase, now in live_phrases(pending, eof):
        dropped = index != expected
        expected = last + 1
        stale = now - phrase.ended > MAX_LAG and not eof.is_set()
        if (dropped or stale) and now - last_warning > 5:
            emit("warning", message="Skipped older audio to catch up with playback.")
            last_warning = now
        if stale:
            previous_end = None
            continue

        def can_refine():
            # Reserve time for translation. Stop and backlog use the fastest path.
            return (index == last and not eof.is_set() and pending.empty()
                    and monotonic() - phrase.ended < REFINE_LAG)

        continuous = not dropped and previous_end is not None and phrase.started - previous_end < CONTEXT_GAP
        caption = models.caption(phrase.samples, continuous=continuous, can_refine=can_refine,
                                 finishing=eof.is_set)
        previous_end = phrase.ended if caption else None
        if caption:
            emit("caption", **caption, lagMs=round((monotonic() - phrase.ended) * 1000),
                 mergedPhrases=last - index + 1,
                 speechDurationMs=round(max(0, phrase.ended - phrase.started) * 1000))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--models", type=Path, required=True)
    args = parser.parse_args()
    try:
        models = Models(args.models)
        models.warm_up()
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
