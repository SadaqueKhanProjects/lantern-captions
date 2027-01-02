"""Render study text. Only the translation input may be rewritten for idioms."""
from dataclasses import dataclass
import re

from pypinyin import Style, lazy_pinyin

if __package__:
    from . import mandarin
    from .conversation import interpret
else:
    import mandarin
    from conversation import interpret


def to_pinyin(chinese):
    syllables = lazy_pinyin(chinese, style=Style.TONE)
    for match in mandarin.DIRECT_TITLE.finditer(chinese):
        index = len(lazy_pinyin(chinese[:match.end(1)])) - 1
        if 0 <= index < len(syllables):
            syllables[index] = mandarin.TITLE_READINGS[match[1]][1]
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
        text = re.sub(r"\.{3,}|。{3,}", "……", text)
        text = re.sub(r"\.(?![0-9])", "。", text)
        text = re.sub(r",(?![0-9])", "，", text)
        text = text.translate(str.maketrans("?!", "？！"))
        text = re.sub(r"([？！])。+", r"\1", text)
    return text


def spoken_rendering(sentence, result):
    """Prefer intact, conversational model alternatives when their scores are close."""
    repeated_source = re.search(r"\b(\w+(?: \w+){1,5})\b[\s,.!?]+\1\b", sentence, re.I)

    def rank(pair):
        text, score = pair
        # Avoid broken output and formal written variants in conversational subtitles.
        damaged = _broken(text) or not re.search("[一-鿿]", text)
        formal = re.search("阁下|贵方|本人认为|吾乃|汝|亦非|故而|兹|在此声明|请勿", text)
        loop = not repeated_source and re.search(r"([一-鿿]{4,})[，。？！、\s]+\1", text)
        return (not damaged, not loop, score - (0.15 if formal else 0))

    choices = [(join_tokens(tokens), score) for tokens, score in zip(result.hypotheses, result.scores)]
    if not choices:
        return ""
    text, score = max(choices, key=rank)
    # Scores are comparable only within this one model call. A close beam
    # can preserve a missing fact without running an extra translator.
    if _lost_detail(sentence, text):
        alternatives = [pair for pair in choices if pair[1] >= score - 0.15
                        and all(rank(pair)[:2]) and _valid_repair(sentence, pair[0])]
        if alternatives:
            text = max(alternatives, key=rank)[0]
    if _broken(text):
        return ""
    # A cut in the middle of a turn can end with a comma. Adding a
    # full stop after it makes an incomplete thought look finished.
    if text.endswith(("，", "、", "；", "：")):
        return text[:-1] + "……"
    if text and text[-1] not in "。！？.!?…」”":
        text += {"?": "？", "!": "！"}.get(sentence[-1], "。")
    return text


# These idioms often occur inside a longer sentence. Keep its subject, tense,
# modifiers and object for the model. Never change the verbatim English caption.
_IDIOMS = [
    # In a decision frame, sleeping on something means postponing a choice.
    # A bare "sleep on it" could also refer to a bed.
    (re.compile(r"\b(if i were you,? i'd|i(?:'ll| will| should| might) need to|we should probably) "
                r"sleep on it(?=[.!?,]|$)", re.I), r"\1 think it over"),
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


# The offline model occasionally gives ordinary conversation a liturgical
# reading. Do not penalise a speaker actually discussing these subjects.
_LITURGICAL = re.compile(r"奉请|世尊|金刚经|最上善根|亦修习|修行修习|发菩提心")
_NEGATIVE = re.compile(r"n['’]t\b|\b(?:no|none|not|never|without|cannot)\b", re.I)
_RELIGIOUS_CONTEXT = re.compile(
    r"\b(?:buddh\w*|religio\w*|pray\w*|monks?|temples?|sutras?|scriptures?|meditat\w*|dharma|rituals?|worship\w*)\b",
    re.I,
)


def english_negative(text):
    return bool(_NEGATIVE.search(text))


def _retry_candidate(sentence, text):
    # Skip retries for explicit digits and common English negatives.
    return (_LITURGICAL.search(text) and re.search(r"\w\.$", sentence)
            and not re.search(r"\d", sentence) and not english_negative(sentence))


def _translate_batch(sentences, tokenizer, translator, width):
    inputs = [tokenizer.encode(model_input(sentence), out_type=str) for sentence in sentences]
    return translator.translate_batch(
        inputs, beam_size=width, num_hypotheses=width, return_scores=True,
        max_decoding_length=96, no_repeat_ngram_size=5,
    )


# For an English line that came from Korean, an extra translation can
# compound an earlier error. Only retry on specific, observable defects.
_COMPOUND_DAY = re.compile(r"\b(?:after tomorrow|before yesterday)\b", re.I)
_TIME_WORDS = (
    (re.compile(r"\btomorrow\b", re.I), re.compile("明天|明日|明[早晚]|第二天|次日")),
    (re.compile(r"\byesterday\b", re.I), re.compile("昨天|昨日|昨[早晚]|前一天")),
)


_NEGATIVE_VERB = re.compile(
    r"\b(?:cannot|can['’]t|won['’]t|don['’]t|doesn['’]t|didn['’]t|(?:do|did|does|will|can) not) "
    r"(?!wait\b|help\b|mind\b|forget\b|worry\b|miss\b|only\b|have to\b)", re.I,
)
_NEGATIVE_ZH = re.compile("不|没|别|无|勿|未|甭|拒绝|禁止|免得|无需|休想")


def _broken(text):
    return (not text or not re.search(r"[一-鿿A-Za-z0-9]", text)
            or bool(re.search(r"[�⁇]|<unk>|<2(?:en|zh)>|[가-힣]", text)))


def figures(text):
    """Compare Arabic numerals without treating grouping commas as extra values."""
    return re.findall(r"\d+(?:\.\d+)?", re.sub(r"(?<=\d),(?=\d{3}(?!\d))", "", text))


def _lost_detail(sentence, text):
    if not _COMPOUND_DAY.search(sentence):
        if any(en.search(sentence) and not zh.search(text) for en, zh in _TIME_WORDS):
            return True
    if _NEGATIVE_VERB.search(sentence) and not _NEGATIVE_ZH.search(text):
        return True
    # Chinese number words need not use Arabic digits. Only treat explicit
    # conflicting figures as a fault, not every change in representation.
    source = figures(sentence)
    target = figures(text)
    return bool(source and target and source != target)


def _needs_repair(sentence, text):
    if _broken(text):
        return True
    words = re.findall("[a-z]+", sentence.lower())
    # Exclude isolated names, abbreviations and brands.
    echo = len(words) >= 3 and words == re.findall("[a-z]+", text.lower())
    if _COMPOUND_DAY.search(sentence):
        return False  # These correspond to 后天 and 前天.
    return echo or _lost_detail(sentence, text) or _retry_candidate(sentence, text)


def _valid_repair(sentence, text):
    # _needs_repair already rejects malformed output. Replacements must also
    # be complete and preserve explicit figures and negatives.
    if _needs_repair(sentence, text) or not re.search("[一-鿿]{2}", text) or "…" in text:
        return False
    if _LITURGICAL.search(text) or _COMPOUND_DAY.search(sentence):
        return False
    if english_negative(sentence) and not _NEGATIVE_ZH.search(text):
        return False
    return figures(sentence) == figures(text)


@dataclass(frozen=True)
class TranslationPart:
    """An English turn, optionally with Mandarin already resolved from Korean."""
    english: str
    chinese: str | None = None


def _sentences(parts):
    for part in parts:
        # A social expression may span two English sentences but have one
        # natural Mandarin equivalent. Do not split or translate it again.
        if part.chinese is not None:
            yield part
        else:
            pattern = r"""(?<!Mr\.)(?<!Ms\.)(?<!Dr\.)(?<!Mrs\.)(?<=[.!?])\s+(?=["“']?[A-Z0-9])"""
            for sentence in re.split(pattern, part.english):
                yield TranslationPart(sentence)


def translate(english, tokenizer, translator, previous="", *, refine=True, can_retry=lambda: True, repair=None):
    parts = [TranslationPart(english)] if isinstance(english, str) else english
    sentences, readings, remaining = [], [], []
    prior = previous
    for part in _sentences(parts):
        sentence = part.english
        sentences.append(sentence)
        reading = (part.chinese, None) if part.chinese is not None else interpret(sentence, previous)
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
            remaining.append(sentence)
        previous = sentence

    if not remaining:
        literal = " ".join(gloss for _, gloss in readings) if all(gloss for _, gloss in readings) else None
        return "".join(zh for zh, _ in readings), literal

    width = 3 if refine else 2
    batch = _translate_batch(remaining, tokenizer, translator, width)
    if len(batch) != len(remaining):
        return None, None
    results = iter(batch)
    parts = [reading[0] if reading else spoken_rendering(sentence, next(results))
             for sentence, reading in zip(sentences, readings)]

    # Reserve at most one extra batch. The worker can reuse the bilingual
    # model in reverse. Standalone callers have only the Argos tokenizer.
    retry = []
    if refine:
        check = _needs_repair if repair else _retry_candidate
        retry = [i for i, part in enumerate(parts) if readings[i] is None and check(sentences[i], part)]
    if retry and not _RELIGIOUS_CONTEXT.search(" ".join([prior, *sentences])) and can_retry():
        try:
            if repair:
                alternatives = repair([model_input(sentences[i]) for i in retry])
            else:
                results = _translate_batch([sentences[i][:-1] for i in retry], tokenizer, translator, width)
                alternatives = [spoken_rendering(sentences[i], r) for i, r in zip(retry, results)]
            for i, replacement in zip(retry, alternatives):
                if _valid_repair(sentences[i], replacement):
                    parts[i] = replacement
        except (RuntimeError, ValueError):
            pass  # Retain the first translation if optional refinement fails.

    # A partial explanation can teach the wrong meaning for a whole caption.
    # Swift derives a word-order gloss from the full Mandarin line in this case.
    if any(_broken(part) for part in parts):
        return None, None
    return "".join(parts), None
