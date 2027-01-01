"""Local caption worker. stdin is signed 16-bit LE 16 kHz mono, stdout is JSONL.

The reader thread segments incoming audio while run() owns inference and
conversation state. Models.caption routes a single phrase and builds its event.
"""
import argparse
from dataclasses import dataclass, field
import json
import math
import os
from pathlib import Path
import queue
import re
import sys
import threading
from time import monotonic

os.environ["HF_HUB_OFFLINE"] = "1"
os.environ["ORT_DISABLE_TELEMETRY"] = "1"
os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"
# The speech models and translators take turns. Let idle OpenMP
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

# Repository tests import engine.worker. The isolated bundle starts worker.py
# directly and must resolve sibling modules from its own Resources directory.
if __package__:
    from . import mandarin
    from .audio_frames import BATCH, RATE, Phrase, lift_quiet_speech, pad_features, pcm_blocks, phrases, speech_features
    from .rendering import join_tokens, to_pinyin, translate
else:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import mandarin
    from audio_frames import BATCH, RATE, Phrase, lift_quiet_speech, pad_features, pcm_blocks, phrases, speech_features
    from rendering import join_tokens, to_pinyin, translate

REFINE_LAG = 1.4
MAX_LAG = 2.5
CONTEXT_GAP = 2.0


def context_gap(language):
    # Mandarin's one-turn translation context expires with its language
    # hint. English recognition prompts have a shorter lifetime.
    return 3.0 if language in ("ko", "zh") else CONTEXT_GAP


def emit(event, **fields):
    print(json.dumps(dict(type=event, **fields), ensure_ascii=False), file=events, flush=True)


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
    features: np.ndarray | None = field(default=None, repr=False, compare=False)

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

    def encode_english(self, audio, features=None):
        # Shorter padding encouraged repeated English sentences in MP4
        # tests. Keep the same input even when reducing the beam under load.
        if features is None:
            features = speech_features(self.whisper, audio)
        return self.whisper.encode(pad_features(features, 1200))

    def recognize(self, audio, continuous, can_refine, *, trace=None):
        previous = self.previous if continuous else None
        self.previous = None
        encoded = self.encode_english(audio, trace.features if trace is not None else None)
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
    # A clipped word can favour the other script. Keep a very short
    # near-tie, or a sub-second reply with support for both languages and
    # very little English. A clear switch must still win immediately.
    if previous in ("ko", "zh"):
        prior = probability(previous)
        if (seconds < 0.75 and english < 0.55
                and 0.12 <= strongest < 0.5 and strongest <= 1.5 * prior):
            return previous
        if (seconds < 1 and english < 0.1 and prior >= 0.12
                and strongest < 0.65 and strongest <= 2.5 * prior):
            return previous
        # A quiet continuation can miss the normal detection threshold
        # despite the preceding language still leading all three scores.
        if (seconds < 1.6 and previous == winner and 0.02 <= strongest < 0.12
                and strongest > 2 * english):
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

    def read(self, audio, encoded, can_refine, finishing, trace, previous=""):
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
        # Stop has no playback deadline. Keep the wider search when draining.
        width = 3 if can_refine() or finishing() else 1
        english = self.gloss(chinese, previous, width)
        return (chinese, english) if english else None

    def gloss(self, chinese, previous, width):
        """Decode the current turns in one batch. Never wait for future audio."""
        parts = mandarin.translation_parts(chinese) if width > 1 else [chinese]
        last_caption = previous
        lines, inputs, pending = [], [], []
        for part in parts:
            reply = mandarin.short_reply(part, previous)
            if not reply:
                text = mandarin.model_input(part, previous)
                text = mandarin.clarify_titles(text, last_caption)
                inputs.append(self.tokenizer.encode(text, out_type=str))
                pending.append(len(lines))
            lines.append(reply)
            previous = part

        if inputs:
            results = self.translator.translate_batch(
                inputs, beam_size=width, num_hypotheses=width, max_decoding_length=80,
                no_repeat_ngram_size=5,
            )
            for index, result in zip(pending, results, strict=True):
                for pieces in result.hypotheses:
                    english = join_tokens(pieces)
                    if ("<unk>" not in english and not HAN.search(english) and not HANGUL.search(english)
                            and re.search("[A-Za-z0-9]", english)):
                        lines[index] = english
                        break
        # Never silently present only the question if the answer failed.
        return " ".join(lines) if all(lines) else None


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
        self.previous_mandarin = ""
        translation = root / "translate"
        self.translator = ctranslate2.Translator(
            str(translation / "model"), device="cpu", compute_type="int8", intra_threads=3,
        )
        self.tokenizer = sentencepiece.SentencePieceProcessor(
            model_file=str(translation / "sentencepiece.model")
        )

    def detect(self, audio, previous, *, trace=None, can_refine=lambda: False):
        whisper = self.multilingual
        features = speech_features(whisper, audio)
        encoded = whisper.encode(pad_features(features, 800))
        scores = dict(whisper.model.detect_language(encoded)[0])
        seconds = len(audio) / RATE
        language = input_language(scores, previous, seconds)
        # Noise can skew the short window towards the wrong language. If
        # both have substantial support, check Whisper's full window with
        # silence padding. Never wait for more audio or retry under backlog.
        if (language in ("ko", "zh") and seconds >= 1.25
                and scores.get("<|ko|>", 0) >= 0.1 and scores.get("<|zh|>", 0) >= 0.1
                and can_refine()):
            full = whisper.encode(pad_features(features, 3000))
            checked = dict(whisper.model.detect_language(full)[0])
            other = "zh" if language == "ko" else "ko"
            if checked.get(f"<|{other}|>", 0) > 0.5:
                language, encoded, scores = other, full, checked
        if trace is not None:
            trace.scores = scores
            # base.en and base share an 80-band log-Mel front end. Only
            # reuse the unpadded features for this phrase, never the encoder.
            if language == "en" and whisper.feat_kwargs == self.speech.whisper.feat_kwargs:
                trace.features = features
        return language, encoded

    def warm_up(self):
        # Initialize both encoders before the app starts sending live audio.
        silence = np.zeros(RATE // 4, dtype=np.float32)
        self.detect(silence, None)
        self.speech.encode_english(silence)

    def caption(self, audio, *, continuous, can_refine, finishing=lambda: False):
        """Commit context only after a complete caption. Recheck the live budget
        before each expensive step because more speech can arrive during inference.
        """
        prior = self.language if continuous else None
        trace = RecognitionTrace()
        language, encoded = self.detect(audio, prior, trace=trace, can_refine=can_refine)
        recognizer = "base.multilingual"
        prior_chinese = self.previous_mandarin if prior == language == "zh" else ""
        self.previous_mandarin = ""
        self.language = None
        # A translated line must never bias the next English transcription.
        previous = self.speech.previous if prior == language == "en" else None
        if language == "zh":
            self.speech.previous = None
            reading = self.mandarin.read(audio, encoded, can_refine, finishing, trace, prior_chinese)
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
                                         previous.text if previous else "", refine=can_refine(),
                                         can_retry=can_refine)
            if not chinese:
                self.speech.previous = None
                return None
        if language == "zh":
            last_turn = mandarin.turns(chinese)[-1]
            self.previous_mandarin = last_turn if len(last_turn) <= 64 else ""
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
        if not eof.is_set() and REFINE_LAG <= now - phrase.ended <= 4.5:
            # The reader may evict a phrase between a size check and a read.
            # No neighbour yet means decode now. None means the reader finished.
            try:
                buffered = pending.get_nowait()
            except queue.Empty:
                yield first, last, phrase, now
                continue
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
    previous_lag = 0.0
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

        continuous = (not dropped and previous_end is not None
                      and phrase.started - previous_end < context_gap(models.language))
        # If the last line ran late, leave more time for the next decode.
        # Only cut optional work when this phrase is also starting to lag.
        # A timely result or a break in dialogue restores the normal budget.
        budget = REFINE_LAG / 2 if continuous and previous_lag >= REFINE_LAG else REFINE_LAG

        def can_refine():
            # Stop disables optional retries. The separate finishing flag
            # preserves the dedicated English and Mandarin decoders on drain.
            return (index == last and not eof.is_set() and pending.empty()
                    and monotonic() - phrase.ended < budget)

        caption = models.caption(phrase.samples, continuous=continuous, can_refine=can_refine,
                                 finishing=eof.is_set)
        previous_end = phrase.ended if caption else None
        if caption:
            previous_lag = monotonic() - phrase.ended
            emit("caption", **caption, lagMs=round(previous_lag * 1000),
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
