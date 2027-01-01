"""Resolve whole Korean turns before a translation through English loses context.

Return aligned English and Mandarin only when the Korean supports both.
Otherwise defer to the existing models. Keep all state in the worker.
"""
import re


# These expressions depend on the social situation. For example, the future
# ending in 잘 먹겠습니다 announces the start of a meal, not a future plan.
_LINES = {
    "안녕하세요": ("Hello.", "您好。"),
    "안녕하십니까": ("Hello.", "您好。"),
    "감사합니다": ("Thank you.", "谢谢您。"),
    "고맙습니다": ("Thank you.", "谢谢您。"),
    "고마워": ("Thanks.", "谢谢。"),
    "미안해": ("Sorry.", "对不起。"),
    "미안해요": ("I'm sorry.", "对不起。"),
    "다녀왔어": ("I'm back!", "我回来啦！"),
    "다녀왔어요": ("I'm back!", "我回来了！"),
    "오랜만이다": ("Long time no see!", "好久不见！"),
    "고마워요": ("Thanks.", "谢谢。"),
    "실례합니다": ("Excuse me.", "打扰一下。"),
    "죄송합니다": ("I'm sorry.", "对不起。"),
    "어서오세요": ("Welcome!", "欢迎！"),
    "맛있게드세요": ("Enjoy your meal.", "请慢用。"),
    "눈치좀챙겨": ("Read the room.", "有点眼力见儿吧。"),
    "눈치좀차려": ("Read the room.", "有点眼力见儿吧。"),
    "아무렇지도않은척하지마": ("Don't pretend you're fine.", "别装作没事。"),
    "배고파요": ("I'm hungry.", "我饿了。"),
    "잘먹겠습니다": ("Thanks for the food!", "谢谢，我开动了。"),
    "잘먹었어": ("Thanks for the meal.", "谢谢招待。"),
    "잘먹었어요": ("Thanks for the meal.", "谢谢招待。"),
    "잘먹었습니다": ("Thanks for the meal.", "谢谢招待。"),
    "안녕히가세요": ("Take care on your way.", "您慢走。"),
    "안녕히계세요": ("Goodbye.", "再见。"),
    "다녀오겠습니다": ("I'm heading out. See you later.", "我出门了，回头见。"),
    "저먼저갈게요": ("I'll head out first.", "我先走了。"),
    "수고하셨습니다": ("Thanks for your hard work.", "辛苦您了。"),
    "수고하셨어요": ("Thanks for your hard work.", "辛苦您了。"),
    "연락드릴게요": ("I'll be in touch.", "我会联系您的。"),
    "먼저들어가보겠습니다": ("I'll be leaving now.", "我先告辞了。"),
    "모르겠어요": ("I'm not sure.", "我不太清楚。"),
}

# 님 marks respect, not gender. Only translate an explicit professional
# title in direct address. 선생님 alone need not mean a schoolteacher.
# Avoid 朴 until the dictionary can disambiguate the surname reading Piáo.
_NAMES = {"김": ("Kim", "金"), "최": ("Choi", "崔"), "윤": ("Yoon", "尹")}
_TITLES = {"변호사": ("Attorney", "律师"), "교수": ("Professor", "教授"),
           "판사": ("Judge", "法官"), "형사": ("Detective", "警官")}
_ADDRESS = {
    "안녕하세요": ("Hello, {}.", "{}，您好。"),
    "감사합니다": ("Thank you, {}.", "{}，谢谢您。"),
    "잠시만요": ("{}, one moment, please.", "{}，请稍等。"),
    "잠깐만요": ("{}, one moment, please.", "{}，请稍等。"),
    "먼저들어가보겠습니다": ("{}, I'll be leaving now.", "{}，我先告辞了。"),
    "질문이있습니다": ("{}, I have a question.", "{}，我有个问题。"),
}

_WHERE = re.compile(r"(지금)?어디(?:세요|에?계세요)")
_PLACES = {"집": ("home", "家"), "회사": ("work", "公司"), "학교": ("school", "学校"),
           "사무실": ("the office", "办公室"), "공항": ("the airport", "机场")}


def _reply(answer, previous):
    # 사다 (buy) and 살다 (live) share 살게. Only treat it as an
    # offer to pay in a meal context with an explicit first-person payer.
    meal = re.fullmatch(r"잘먹(?:었습니다|었어|었어요)[.!。！]*", previous)
    offer = re.fullmatch(r"(다음에[는]?|다음엔|이번에[는]?|이번엔|오늘은)?(?:내가|제가)살게요?", answer)
    if meal and offer:
        when = offer[1] or ""
        if when.startswith("다음"):
            return "It's on me next time.", "下次我请客。"
        if when.startswith("오늘"):
            return "It's on me today.", "今天我请客。"
        return "It's on me this time.", "这次我请客。"

    # A location on its own can label a place. Only a preceding "Where
    # are you?" licenses the implied "I'm at ..." in the answer.
    if _WHERE.fullmatch(previous.rstrip("?？.")):
        match = re.fullmatch(r"(.+?)(?:이에요|예요|이요|요|입니다)", answer)
        if match and match[1] in _PLACES:
            en, zh = _PLACES[match[1]]
            return f"I'm at {en}.", f"我在{zh}。"

    if not previous.endswith(("?", "？")):
        return None
    question = previous[:-1]
    # 네 can confirm a negative. Limit this to closed questions. A bare
    # 아니요 disputes the premise but gives no explicit replacement verb.
    if re.fullmatch(r"안가(?:요|세요|시나요)|가지않(?:아요|으세요|으시나요)", question):
        if answer in ("네", "예"):
            return "That's right.", "对，不去。"
        if answer in ("아니요", "아뇨"):
            return "No, that's not right.", "不是的。"
        if answer in ("네안가요", "네,안가요"):
            return "That's right, I'm not going.", "对，我不去。"
        if answer in ("아니요가요", "아니요,가요"):
            return "Actually, I'm going.", "不，我去。"
    if re.fullmatch(r"(?:증거|시간|질문|우산|약속|돈)(?:이|가)?있(?:어요|으세요|습니까)", question):
        if answer in ("없어요", "없습니다", "아니요", "아뇨"):
            return "No.", "没有。"
        if answer in ("있어요", "있습니다", "네", "예"):
            return "Yes.", "有。"
    if question in ("괜찮아요", "괜찮으세요", "괜찮으십니까") and answer == "괜찮아요":
        return "I'm fine.", "我没事。"
    return None


def interpret(text: str, previous: str = "") -> tuple[str, str] | None:
    """Ignore recognition spacing locally, never alter the transcript."""
    current = "".join(text.split())
    body = current.rstrip(".。?!？！")
    where = _WHERE.fullmatch(body)
    if where:
        return ("Where are you now?", "您现在在哪儿？") if where[1] else ("Where are you?", "您在哪儿？")
    # A greeting can end with rising intonation even in direct address.
    if ("?" in current or "？" in current) and not re.fullmatch(r"(?:[가-힣]+님[,，]?)?안녕(?:하세요|하십니까)", body):
        return None  # 네? asks for clarification. It is not an affirmative.
    if body in _LINES:
        return _LINES[body]
    address = re.fullmatch(r"([가-힣])([가-힣]+)님[,，]?([가-힣]+)", body)
    if address and address[1] in _NAMES and address[2] in _TITLES and address[3] in _ADDRESS:
        name, hanzi = _NAMES[address[1]]
        role, title = _TITLES[address[2]]
        en, zh = _ADDRESS[address[3]]
        return en.format(f"{role} {name}"), zh.format(hanzi + title)
    # A respectful dative ending marks the person being asked. A bare
    # surname here should not become possession ("my lawyer").
    request = re.fullmatch(r"([가-힣])([가-힣]+)님께(?:한번)?(?:여쭤|물어)볼게요", body)
    if request and request[1] in _NAMES and request[2] in _TITLES:
        name, hanzi = _NAMES[request[1]]
        role, title = _TITLES[request[2]]
        return f"I'll ask {role} {name}.", f"我去问问{hanzi}{title}。"
    return _reply(body, "".join(previous.split()))


def turns(text):
    """Only split clear sentence endings between Korean phrases, never decimals."""
    parts = re.split(r"(?<=[가-힣][?!。.！？])\s*(?=[가-힣])", text)
    return parts if len(parts) <= 3 else [text]


def plan(text, previous):
    """Keep model context intact unless at least one turn can be resolved locally."""
    items = []
    for part in turns(text):
        items.append((part, interpret(part, previous)))
        previous = part
    # Two complete questions are easily collapsed into a single reply.
    questions = len(items) > 1 and all(part.endswith(("?", "？")) for part, _ in items)
    return items if questions or any(pair for _, pair in items) else [(text, None)]


def model_input(text):
    # Whisper often puts a full stop after a polite question.
    if text.rstrip(".").endswith(("시겠어요", "실래요", "까요", "습니까")):
        return text.rstrip(".") + "?"
    return text
