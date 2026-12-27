"""Render study text. Only the translation input may be rewritten for idioms."""
import re

from pypinyin import Style, lazy_pinyin

if __package__:
    from .conversation import interpret
else:
    from conversation import interpret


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
