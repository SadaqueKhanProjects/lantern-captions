"""Prepare Mandarin dialogue for the English gloss only.

X-ASR typically returns no punctuation. A single audio window can cover
several speakers, or end halfway through a thought. Feeding the whole
prior exchange to a sentence translator can silently drop the reply.
"""
import re

from pypinyin import lazy_pinyin


# Split only at strong boundaries. In particular, 了 often precedes an
# object, and 有没有 can be part of a single question.
BOUNDARY = re.compile(
    r"(?<=[。？！!?])(?![。？！!?])|(?<!干吗)(?<=吗)(?![啡。？！!?])"
    r"|(?:(?<=对吧)|(?<=^是吧)|(?<=没问题吧))(?![。？！!?])"
    r"|(?<=[啊呀])(?=你[们的]|我[们的]|可是|但是|不过)"
    r"|(?<=[呢啊])(?=别[再做])|(?<=的)(?=再.{1,6}吗)"
)
QUESTION = re.compile(
    r"(?:吗|对吧|是吧|没问题吧|了没有|对不对|是不是|好不好)$"
    r"|^(?:请问|那)?(?:你们?|您|他|她|我们)?(?:有没有|是不是|能不能|会不会|可不可以)"
)
TRIM = " ，,。？！.!?～~"


def turns(text):
    """Keep at most three parts in one translation batch."""
    # A tag in the middle of a request is not necessarily a speaker
    # change. Splitting it can reverse who is giving something to whom.
    if re.search(r"(?:是|对|好)吧[?？ ，,]*(?:给|帮|让|替)我", text):
        return [text]
    parts = [s.strip(" ，,") for s in BOUNDARY.split(text) if s.strip(TRIM)]
    if (len(parts) == 1 and text.endswith("为什么") and re.search("不应该|不能|不可以|不肯|不愿意", text)
            and not re.search("说|告诉|知道|解释|明白|理解", text)):
        # A challenge after a negative statement can disappear from the gloss.
        return [text[:-3], text[-3:]]
    if len(parts) == 2 and QUESTION.search(parts[0].rstrip(TRIM)):
        # Confirmation plus explanation, or a follow-up question plus reply.
        reply = re.fullmatch(r"(没错|是的|不是的|对的)(?=[他她我你这那A-Za-z])(.+)", parts[1])
        followup = re.fullmatch(r"(有没有.+?)((?:一般|通常)不[会是])", parts[1])
        if reply or followup:
            parts[1:] = (reply or followup).groups()
    return parts if 1 < len(parts) <= 3 else [text]


def translation_parts(text):
    """Let the model keep short asides with their punctuated sentences."""
    parts = turns(text)
    if len(parts) == 1 or not re.search(r"[。？！!?].+", text):
        return parts
    # A name, interjection or qualifier loses its referent in isolation.
    # Keep an actual question and answer separate, especially a denial.
    if len(parts) == 2 and QUESTION.search(parts[0].rstrip(TRIM)):
        return parts
    if any(len(part.strip(TRIM)) <= 4 for part in parts[1:]):
        return [text]
    return parts


def short_reply(current, previous):
    """Resolve a few ambiguous replies only after a matching question."""
    question = previous.rstrip(TRIM)
    if not QUESTION.search(question) or re.search(r"[?？]", current):
        return None
    # A hesitation isn't part of the answer. Match the entire remainder.
    answer = re.sub(r"^[啊嗯呃哦][ ，,～~]*", "", current.strip(TRIM))
    # A bare yes/no after a negative question can reverse the meaning
    # in English. Preserve the stated action if the answer repeats it.
    negative = re.fullmatch(r"(?:你|您)(?:今天|明天|现在)?不(来|去|走|吃|喝)(?:了)?吗", question)
    if negative:
        verb = negative[1]
        action = {"来": "coming", "去": "going", "走": "leaving",
                  "吃": "eating", "喝": "drinking"}[verb]
        if re.fullmatch(rf"(?:(?:对|是的|没错)[，, ]*)?我?不{verb}了?", answer):
            return f"No, I'm not {action}."
        if re.fullmatch(rf"(?:(?:不是|不)[，, ]+)?我?{verb}", answer):
            return f"Yes, I am {action}."
    if answer in ("对", "对对", "对的", "没错", "是的"):
        return "That's right."
    if answer in ("还没", "还没有") and re.search(r"有|过|了|没", question):
        return "Not yet."
    if answer in ("没", "没有") and re.search(r"有|过|了|没", question):
        return "No."
    if answer in ("会", "不会") and re.match(r"(?:那|请问)?(?:你们?|您|他|她)会(?!议|计|员)", question):
        return "Yes." if answer == "会" else "No."
    # Preserve the verb. "I don't know" and "No" answer different questions.
    if re.match(r"你(?!们)", question):
        if answer in ("我有", "有") and question.startswith("你有"):
            return "Yes, I do."
        if answer == "不知道" and "知道" in question:
            return "I don't know."
        if "听到" in question and "我说" in question:
            return {"听到了": "I heard you.", "没听到": "I didn't hear you."}.get(answer)
    return None


# Only join unfinished frames to compatible predicates. Do not carry a
# speaker or tense across a new subject, command or complete sentence.
REACTION = re.compile(r"我(?:们)?(?:当时|那时候|刚才|本来)")
INTENT = re.compile(r"我(?:们)?(?:一直)?(?:都)?(?:非常[地的]?)?(?:想要|希望|打算|准备)")


# Require the same surname and professional title in adjacent captions.
# This avoids interpreting e.g. 白 as a colour or 高 as a description.
TITLES = {"老师": "Teacher", "医生": "Doctor", "律师": "Lawyer", "法官": "Judge", "教授": "Professor"}
SURNAME = "[白高方王黄朱林金钱马石江宋丁周吴李陈张刘赵孙杨许徐郑何任戴梁邓冯蔡陆魏严郭罗沈姚曾]"
NAME = re.compile(rf"({SURNAME})(老师|医生|律师|法官|教授)")
# A title or possible name selects the specialist for this turn.
# Avoid treating an ambiguous surname by itself as evidence of a person.
NAMED_REFERENCE = re.compile(
    rf"{SURNAME}(?:先生|女士|小姐|警官|主任|经理|总监)"
    rf"|(?:^|[，,。？！!?]){SURNAME}[一-鿿]{{1,2}}(?=[，,。？！!?])"
    r"|律师事务所|人民法院|检察院|[A-Za-z]{3,}"
)


def prefer_qingyi(text, *, linked=False):
    # Keep a follow-up pronoun on the same route as its named antecedent.
    return bool(NAME.search(text) or NAMED_REFERENCE.search(text)
                or (linked and text.startswith(("他", "她", "它", "这位", "那位"))))


# 曾 and 任 have different readings as family names. Before 教授 they
# can also be verbs or adverbs, as in 我曾教授英语. Require an address
# boundary for these surnames so ordinary prose keeps its usual reading.
TITLE_READINGS = {"曾": ("Zeng", "zēng"), "任": ("Ren", "rén")}
DIRECT_TITLE = re.compile(
    r"(?:^|[ ，。？！,!?]|请问|谢谢|麻烦|您好|你好)([曾任])"
    r"(?=老师|医生|律师|法官|教授|先生|女士|小姐|警官|主任|经理|总监)"
)


def clarify_titles(text, previous):
    def replace(match):
        if match[0] not in previous:
            return match[0]
        if match[1] in TITLE_READINGS:
            if not any(m.start(1) == match.start() for m in DIRECT_TITLE.finditer(text)):
                return match[0]
            surname = TITLE_READINGS[match[1]][0]
        else:
            surname = lazy_pinyin(match[1])[0].capitalize()
        return f"{TITLES[match[2]]} {surname}"

    return NAME.sub(replace, text)


def model_input(current, previous, *, argos=True):
    """Restore a missing frame or clarify a word sense in a local copy."""
    # With a final question mark Argos can drop the verb in 想吃什么？
    text = re.sub(r"(?<=[吃喝做]什么)[?？]$", "", current) if argos else current
    prior = previous.rstrip(" ，,～~")
    if not QUESTION.search(text) and not text.endswith(("?", "？")):
        # Recover an omitted subject only for a matching location/movement
        # answer. A question addressed to 你 is answered in the first person.
        where = re.fullmatch(r"([你他她])(?:现在|刚才|刚刚|已经)?(在|去|回)了?哪[里儿]?了?[呢啊]?", prior.rstrip(TRIM))
        if where and re.fullmatch(r"(?:在|去|回)(?!哪|不|答|忆|来吧).{1,10}", text):
            if where[2] == text[0] or (where[2] == "去" and text.startswith("回")):
                return ("我" if where[1] == "你" else where[1]) + text
        if REACTION.fullmatch(prior) and re.match(r"为之|觉得|感到|以为|非常|特别|很|真的很", text):
            return prior + text
        if INTENT.fullmatch(prior) and re.match(r"自己|能够|能有|有一个|有更多|把|成为|学会", text):
            return prior + text
    # A job/study question may have a false start before 什么样的…
    if (re.fullmatch(r"那?你(?:们)?(?:兼职|上学|实习|上班|工作)(?:平常|通常|一般|平时)都?", prior)
            and re.match(r"(?:就是)?(?:去)?(?:做|学|干)的?什么", text)):
        return prior + text
    if re.search(r"钱|开销|花费|工资|收入|预算|买.+(?:衣服|东西|用品)", prior) and "足够花" not in text:
        # In a spending discussion 够花 refers to money, not flowers.
        text = re.sub(r"够花(?=(?:的|了|吗)?$)", "够用", text)
        if "钱" in prior and text.startswith("还是"):
            text = re.sub(r"打工的([？?]?)$", r"打工赚的\1", text)
    # Mark an appositive description of the same person. With no pauses
    # the translator can invent a companion ("with a man ...").
    if re.match(r"[他她](?!们)", text):
        text = re.sub(r"(?<=[校店院家站室司])(一个[男女]的)(?=个子|身高|头发|年纪)", r"，\1，", text)
    if re.search(r"要走了|离开|淘汰|辞职", prior):
        text = re.sub(r"不走[，,]?走的(就是|是)", r"不离开，离开的\1", text)
    return text
