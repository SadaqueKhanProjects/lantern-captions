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
    from . import korean, mandarin
    from .audio_frames import BATCH, RATE, Phrase, lift_quiet_speech, pad_features, pcm_blocks, phrases, speech_features
    from .rendering import TranslationPart, english_negative, figures, join_tokens, to_pinyin, translate
else:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    import korean
    import mandarin
    from audio_frames import BATCH, RATE, Phrase, lift_quiet_speech, pad_features, pcm_blocks, phrases, speech_features
    from rendering import TranslationPart, english_negative, figures, join_tokens, to_pinyin, translate

REFINE_LAG = 1.4
MAX_LAG = 2.5
CONTEXT_GAP = 2.0


def context_gap(language):
    # Source context expires with the language hint. English also uses
    # the shorter gap for its separate recognition prompt.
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


def _matches_source(source, line):
    """Prefer a close English alternative that preserves explicit cues."""
    if source.endswith(("?", "？")) and not line.endswith("?"):
        return False
    lower = line.lower()
    if any(word in source for word in ("내일", "明天", "明早", "明晚")) and "tomorrow" not in lower:
        return False
    # Last night is a more specific rendering of 昨晚 than yesterday.
    night = any(word in source for word in ("昨晚", "昨天晚上", "어젯밤", "어제 밤"))
    if night and "last night" not in lower and "yesterday evening" not in lower:
        return False
    if not night and any(word in source for word in ("어제", "昨天", "昨早")) and "yesterday" not in lower:
        return False
    digits = figures(source)
    return not digits or digits == figures(line)


_CONTROL_TOKENS = {"<unk>", "<2zh>", "<2en>"}


def english_candidate(result, tokenizer=None, *, source=""):
    """Keep the first usable candidate unless a close one restores a detail."""
    scores = getattr(result, "scores", None)
    first = None
    for index, pieces in enumerate(result.hypotheses):
        if not pieces or not _CONTROL_TOKENS.isdisjoint(pieces):
            continue
        line = tokenizer.decode(pieces).strip() if tokenizer else join_tokens(pieces)
        # QuickMT sometimes adds a decorative emoji to a spoken thanks.
        line = re.sub(r"[\u2600-\u27bf\U0001f300-\U0001faff\ufe0f]+$", "", line).strip()
        if (line and "�" not in line and "⁇" not in line and not HAN.search(line) and not HANGUL.search(line)
                and re.search("[A-Za-z0-9]", line)):
            if first is None:
                first = line
                if not source or not scores:
                    return first
                floor = scores[index] - 0.15
            if (scores[index] >= floor and _matches_source(source, line)
                    and english_negative(first) == english_negative(line)
                    and (not figures(first) or figures(first) == figures(line) or figures(source))):
                return line
    return first


class KoreanSpeech:
    """Resolve supported Korean speech acts before the English pivot."""

    def __init__(self, whisper, tokenizer, target, translator):
        self.decoder = SpeechDecoder(whisper, language="ko")
        self.tokenizer = tokenizer
        self.target = target
        self.translator = translator

    @staticmethod
    def confident(reading):
        return reading.clear_speech and reading.score >= -0.65

    def read(self, encoded, can_refine, *, previous="", trace=None):
        readings = self.decoder.decode(encoded, 3 if can_refine() else 1)
        if trace is not None:
            trace.readings = readings
        if not readings or not HANGUL.search(readings[0].text):
            return None
        text = readings[0].text
        plan = korean.plan(text, previous) if self.confident(readings[0]) else [(text, None)]
        pending = [korean.model_input(source) for source, pair in plan if not pair]
        decoded = []
        if pending:
            # One QuickMT batch for the unresolved turns. Keep Korean-specific
            # translations aligned with them even when the lengths differ.
            inputs = [self.tokenizer.encode(s, out_type=str) + ["</s>"] for s in pending]
            width = 2 if can_refine() else 1
            results = self.translator.translate_batch(
                inputs, beam_size=width, num_hypotheses=width, max_decoding_length=80,
                no_repeat_ngram_size=5, disable_unk=True, return_scores=True,
            )
            if len(results) != len(pending):
                return None
            decoded = [english_candidate(result, self.target, source=source)
                       for source, result in zip(pending, results)]
            if not all(decoded):
                return None

        translations = iter(decoded)
        return [TranslationPart(*pair) if pair else TranslationPart(next(translations)) for _, pair in plan]


class MandarinSpeech:
    """Keep the speaker's words for study. Only the English gloss is translated."""

    def __init__(self, whisper, model, tokenizer, translator, qingyi_tokenizer, qingyi):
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
        self.qingyi_tokenizer = qingyi_tokenizer
        self.qingyi = qingyi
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
        english = self.gloss(chinese, previous, width, can_retry=can_refine)
        return (chinese, english) if english else None

    def repair_chinese(self, sentences):
        """Use the resident bilingual model in reverse, without a reload."""
        inputs = [["<2zh>"] + self.qingyi_tokenizer.encode(s, out_type=str) for s in sentences]
        results = self.qingyi.translate_batch(
            inputs, beam_size=2, no_repeat_ngram_size=4, repetition_penalty=1.05, max_decoding_length=96,
        )
        lines = []
        for sentence, result in zip(sentences, results, strict=True):
            # Keep the slot even if this turn has no usable replacement.
            pieces = result.hypotheses[0] if result.hypotheses else None
            if not pieces or not _CONTROL_TOKENS.isdisjoint(pieces):
                lines.append(None)
                continue
            text = join_tokens([self.simplify.convert(self.qingyi_tokenizer.decode(pieces))])
            if text and text[-1] not in "。！？…」”":
                text += {"?": "？", "!": "！"}.get(sentence[-1], "。")
            lines.append(text)
        return lines

    def _translate_turns(self, turns, lines, width, specialist):
        """Translate one group and put results back in their original slots."""
        tokenizer = self.qingyi_tokenizer if specialist else self.tokenizer
        translator = self.qingyi if specialist else self.translator
        # QingYi requires the target token before the encoded sentence.
        prefix = ["<2en>"] if specialist else []
        inputs = []
        for _, part, previous, last_caption in turns:
            text = mandarin.model_input(part, previous, argos=not specialist)
            text = mandarin.clarify_titles(text, last_caption)
            inputs.append(prefix + tokenizer.encode(text, out_type=str))
        if specialist:
            width = min(width, 2)
        options = (dict(repetition_penalty=1.05, no_repeat_ngram_size=4)
                   if specialist else dict(no_repeat_ngram_size=5))
        results = translator.translate_batch(
            inputs, beam_size=width, num_hypotheses=width, max_decoding_length=80, return_scores=True, **options,
        )
        if len(results) != len(turns):
            return
        for (index, source, _, _), result in zip(turns, results):
            lines[index] = english_candidate(result, tokenizer if specialist else None, source=source)

    def gloss(self, chinese, previous, width, *, can_retry=None):
        """Resolve exact replies first. Limit the remaining work to two batches."""
        parts = mandarin.translation_parts(chinese) if width > 1 else [chinese]
        last_caption = previous
        lines, batches = [], {}
        specialist = False
        for index, part in enumerate(parts):
            reply = mandarin.short_reply(part, previous)
            lines.append(reply)
            specialist = mandarin.prefer_qingyi(part, linked=specialist)
            if not reply:
                batches.setdefault(specialist, []).append((index, part, previous, last_caption))
            previous = part

        for group, (specialist, turns) in enumerate(batches.items()):
            # The second group is mandatory, but it can use greedy decoding.
            budget = width if not group or can_retry is None or can_retry() else 1
            self._translate_turns(turns, lines, budget, specialist)
            missing = [turn for turn in turns if not lines[turn[0]]]
            if missing and len(batches) == 1 and width > 1 and can_retry and can_retry():
                self._translate_turns(missing, lines, 1, not specialist)
        # Never silently present only the question if the answer failed.
        return " ".join(lines) if all(lines) else None


class Models:
    _preview = None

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
            sentencepiece.SentencePieceProcessor(model_file=str(root / "quickmt-ko-en/src.spm.model")),
            sentencepiece.SentencePieceProcessor(model_file=str(root / "quickmt-ko-en/tgt.spm.model")),
            ctranslate2.Translator(str(root / "quickmt-ko-en"), device="cpu", compute_type="int8", intra_threads=2),
        )
        self.mandarin = MandarinSpeech(
            self.multilingual, root / "x-asr",
            sentencepiece.SentencePieceProcessor(model_file=str(root / "mandarin/sentencepiece.model")),
            ctranslate2.Translator(str(root / "mandarin/model"), device="cpu", compute_type="int8", intra_threads=2),
            sentencepiece.SentencePieceProcessor(model_file=str(root / "qingyi/spm.model")),
            ctranslate2.Translator(str(root / "qingyi"), device="cpu", compute_type="int8", intra_threads=2),
        )
        self.fast_english = SpeechDecoder(self.multilingual, language="en")
        self.language = None
        self.previous_turn = ""
        translation = root / "translate"
        self.translator = ctranslate2.Translator(
            str(translation / "model"), device="cpu", compute_type="int8", intra_threads=3,
        )
        self.tokenizer = sentencepiece.SentencePieceProcessor(
            model_file=str(translation / "sentencepiece.model")
        )

    def _first_window(self, audio):
        whisper = self.multilingual
        features = speech_features(whisper, audio)
        encoded = whisper.encode(pad_features(features, 800))
        scores = dict(whisper.model.detect_language(encoded)[0])
        return features, encoded, scores

    def discard_preview(self):
        self._preview = None

    def prepare(self, audio):
        # No language decision, context update or output before confirmation.
        self.discard_preview()
        try:
            self._preview = audio, self._first_window(audio)
        except (RuntimeError, ValueError):
            pass  # Optional. A confirmed phrase still uses the normal path.

    def detect(self, audio, previous, *, trace=None, can_refine=lambda: False):
        whisper = self.multilingual
        cached, self._preview = self._preview, None
        if cached is not None and np.array_equal(audio, cached[0]):
            features, encoded, scores = cached[1]
        else:
            features, encoded, scores = self._first_window(audio)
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
        # Linguistic context is separate from the English recogniser prompt.
        # Only consecutive source turns in the same language are eligible.
        context = self.previous_turn if prior == language else ""
        self.previous_turn = ""
        self.language = None
        # A translated line must never bias the next English transcription.
        chinese = None
        if language == "zh":
            self.speech.previous = None
            reading = self.mandarin.read(audio, encoded, can_refine, finishing, trace, context)
            if not reading:
                return None
            chinese, english = reading
            if trace.transducer_text:
                recognizer = "x-asr.zh-en"
        elif language == "ko":
            self.speech.previous = None
            reading = self.korean.read(encoded, can_refine, previous=context, trace=trace)
            if not reading:
                return None
            english = " ".join(part.english for part in reading)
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
        if chinese is None:
            inputs = reading if language == "ko" else english
            chinese, literal = translate(inputs, self.tokenizer, self.translator,
                                         context if language == "en" else "", refine=can_refine(),
                                         can_retry=can_refine, repair=self.mandarin.repair_chinese)
            if not chinese:
                self.speech.previous = None
                return None
        if language == "zh":
            last_turn = mandarin.turns(chinese)[-1]
        elif language == "ko":
            best = trace.readings[0] if trace.readings else None
            last_turn = korean.turns(best.text)[-1] if best and KoreanSpeech.confident(best) else ""
        else:
            # A clear two-word question can guide interpretation even if it
            # was too short to seed the speech recogniser's next prompt.
            best = trace.readings[0] if trace.readings else None
            trusted = (recognizer == "base.en" and best and best.clear_speech
                       and best.score >= -0.35 and best.text == english)
            last_turn = english if trusted else ""
        limit = 64 if language == "zh" else 128
        self.previous_turn = last_turn if len(last_turn) <= limit else ""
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


class LiveQueue(queue.Queue):
    """Two confirmed phrases plus one opportunistic job for an idle decoder.

    Only the consumer's blocking get can run preparation. The reader's
    eviction, lookahead and refinement checks see only confirmed phrases.
    """

    def __init__(self, eof, prepare):
        super().__init__(maxsize=2)
        self.eof = eof
        self.prepare = prepare
        self._waiting = False
        self._preview = None

    def offer(self, samples):
        # Use the queue's own condition so going idle and waking up cannot
        # race a confirmed phrase. Previews never occupy a queue slot.
        with self.not_empty:
            if self._waiting and not self._qsize() and not self.eof.is_set():
                self._preview = samples
                self.not_empty.notify()

    def get(self, block=True, timeout=None):
        if not block or timeout is not None:
            return super().get(block, timeout)
        while True:
            with self.not_empty:
                self._waiting = True
                try:
                    self.not_empty.wait_for(lambda: self._qsize() or self._preview is not None)
                finally:
                    self._waiting = False
                samples, self._preview = self._preview, None
                if self._qsize():
                    item = self._get()
                    self.not_full.notify()
                    return item
            # The reader can still enqueue audio while inference runs.
            if not self.eof.is_set():
                self.prepare(samples)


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
    eof = threading.Event()
    pending = LiveQueue(eof, models.prepare)
    source = phrases(pcm_blocks(fd, eof), models.vad, on_pause=pending.offer)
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
            models.discard_preview()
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

    models.discard_preview()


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
