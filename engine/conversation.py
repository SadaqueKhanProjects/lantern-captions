"""Conservative English dialogue readings for the offline caption worker.

Each rule covers a whole utterance. The second line restates the Mandarin
in English for learners. Anything outside these patterns stays with the model.
"""

from __future__ import annotations

import re


# The alternatives in each row share a reading, including register and tone.
# Keep ambiguous replies out of this table unless the wording itself is clear.
_LINES = (
    # Greetings and everyday exchanges
    ("hi|hello|hey there", "你好。", "Hello."),
    ("hey", "嘿！", "Hey!"),
    ("i'm sorry|i am sorry|sorry", "对不起。", "I'm sorry."),
    ("did you eat|have you eaten|have you eaten yet", "你吃饭了吗？", "Have you had a meal yet?"),
    ("what time is it|what time is it now", "现在几点了？", "What time is it now?"),
    ("good morning", "早上好。", "Good morning."),
    ("good afternoon", "下午好。", "Good afternoon."),
    ("good evening", "晚上好。", "Good evening."),
    ("good night|goodnight", "晚安。", "Good night."),
    ("how are you|how are you doing|how're you doing", "你好吗？", "How are you?"),
    ("how are you today|how are you doing today", "你今天怎么样？", "How are you today?"),
    ("hello, how are you|hi, how are you|hello how are you|hi how are you", "你好，你好吗？", "Hello, how are you?"),
    ("how's it going|how are things|how's things", "最近怎么样？", "How have things been lately?"),
    ("how have you been|how've you been", "你最近怎么样？", "How have you been lately?"),
    ("what's up|what is up|what's going on", "怎么了？", "What's happening?"),
    ("what are you up to|whatcha doing", "你在忙什么？", "What are you busy doing?"),
    ("long time no see", "好久不见！", "I haven't seen you in ages!"),
    ("nice to meet you|pleased to meet you", "很高兴认识你。", "I'm glad to meet you."),
    ("see you later|catch you later|see you in a bit|see ya later", "回头见！", "See you later!"),
    ("take care|look after yourself|take care of yourself", "照顾好自己。", "Take good care of yourself."),
    ("thank you|thanks", "谢谢你。", "Thank you."),
    ("thank you so much|thanks so much|thank you very much", "太感谢你了！", "Thank you so much!"),
    ("you're welcome|you are welcome|don't mention it", "不客气。", "You're welcome."),
    ("no worries|no problem|no big deal|it's no big deal", "没事。", "It's no big deal."),
    ("my bad|that was my fault", "是我的错。", "It's my fault."),
    ("i'm so sorry|i am so sorry|i'm really sorry", "我真的很抱歉。", "I'm really sorry."),
    ("i didn't mean it|i didn't mean to", "我不是故意的。", "I didn't do it on purpose."),
    ("it's all good|it's all right|it's alright", "没事。", "It's all right."),
    ("forget it|never mind|nevermind", "算了吧。", "Let's drop it."),
    ("fair enough", "有道理。", "That makes sense."),

    # Short turns. Match a whole reply so "yeah, right" and longer
    # sentences still get their own context and tone checks.
    ("yeah|yep|yes", "嗯。", "Yes."),
    ("yeah, totally|yeah totally|yeah, exactly|yes, exactly", "没错。", "That's right."),
    ("uh-huh|mm-hmm|mhm", "嗯。", "Mm-hmm."),
    ("oh|oh oh|oh, oh", "哦。", "Oh."),
    ("oh, okay|oh okay|oh, i see|oh i see", "哦，明白了。", "Oh, I understand."),
    ("okay|ok|all right|alright", "好的。", "Okay."),

    # Requests, permission and decisions
    ("give me a hand|give me a hand here|lend me a hand", "帮我一下吧。", "Please give me a little help."),
    ("i could use a hand|i could use some help", "我需要帮忙。", "I need some help."),
    ("can i give you a hand|need a hand|do you need a hand", "要我帮忙吗？", "Would you like me to help?"),
    ("would you mind giving me a hand|would you mind helping me", "能麻烦你帮我一下吗？", "Could I trouble you to help me?"),
    ("after you|you go first", "你先请。", "Please go first."),
    ("go for it", "试试吧。", "Give it a try."),
    ("take your time|no rush|there's no rush", "慢慢来，不着急。", "Take your time. There's no rush."),
    ("hang on a second|hold on a second|give me a sec|give me a second|just a sec|just a minute|just give me a second|just give me a minute", "稍等一下。", "Wait a moment."),
    ("hold your horses", "别着急。", "Don't rush."),
    ("it's up to you|it is up to you|that's up to you|up to you|your call|it's your call|you decide", "你决定吧。", "You decide."),
    ("it's entirely up to you|it's totally up to you|it's all up to you", "全由你决定。", "It's entirely for you to decide."),
    ("i'll leave it up to you|i'll leave it to you", "交给你决定吧。", "I'll let you decide."),
    ("it's up to me|it's my call", "由我决定。", "I decide."),
    ("it's up to us|it's our call", "由我们决定。", "We decide."),
    ("it's not up to me|it isn't up to me|it's not my call", "这不是我能决定的。", "This isn't something I can decide."),
    ("either is fine|either works for me|either way is fine", "哪个都行。", "Either one is fine."),
    ("sounds good|sounds good to me|sounds like a plan", "听起来不错。", "That sounds good."),
    ("let me think about it|let me sleep on it", "让我再考虑一下。", "Let me think it over."),
    ("i'm on the fence|i haven't made up my mind", "我还没拿定主意。", "I haven't decided yet."),
    ("i changed my mind|i've changed my mind", "我改主意了。", "I've changed my mind."),
    ("count me in", "算我一个。", "Count me in."),
    ("count me out", "别算我。", "Don't include me."),

    # Time, travel and getting things done
    ("i'm running late|i am running late|i'm gonna be late|i'm going to be late", "我快迟到了。", "I'm about to be late."),
    ("we're running late|we are running late|we're gonna be late|we're going to be late", "我们快迟到了。", "We're about to be late."),
    ("i'm running a little late|i'm running a bit late|i'll be a little late", "我会晚一点到。", "I'll arrive a little late."),
    ("i'm running behind schedule|i'm behind schedule", "我落后于计划了。", "I'm behind schedule."),
    ("i'm on my way|i am on my way", "我已经在路上了。", "I'm already on my way."),
    ("i want to go home|i wanna go home", "我想回家。", "I want to go home."),
    ("i want to go home today|i wanna go home today", "我今天想回家。", "I want to go home today."),
    ("let's go home|let's head home", "我们回家吧。", "Let's go home."),
    ("it's raining a lot outside|it's raining hard outside|it's raining heavily outside|"
     "there's a lot of rain out here|there's a lot of rain out there|there's a lot of rain outside|"
     "it's raining a lot out here|it's raining a lot out there|it's raining hard out there",
     "外面雨下得很大。", "It's raining hard outside."),
    ("i'll be right back|be right back", "我马上回来。", "I'll be back right away."),
    ("i've got to go|i gotta go|i've gotta go|i have to go|i'd better get going", "我得走了。", "I have to leave."),
    ("let's hit the road|let's get going|let's head out", "我们出发吧。", "Let's set off."),
    ("let's call it a day|let's wrap it up for today", "今天就到这儿吧。", "Let's stop here for today."),
    ("we're running out of time|we are running out of time", "我们快没时间了。", "We're almost out of time."),
    ("i lost track of time", "我忘了看时间。", "I forgot to check the time."),
    ("it slipped my mind|i completely forgot", "我给忘了。", "I forgot about it."),
    ("better late than never", "晚点做总比不做好。", "Doing it late is better than not doing it at all."),

    ("it's not the end of the world|it isn't the end of the world|it is not the end of the world", "没那么严重。", "It's not that serious."),
    ("it's not that i don't care|it's not that i do not care|it isn't that i don't care", "我不是不在乎。", "It's not that I don't care."),
    ("why don't we leave now|why don't we go now|why not leave now", "我们现在就走吧，好吗？", "Let's leave now, shall we?"),
    ("what are you waiting for", "你还在等什么？", "What are you still waiting for?"),
    ("go ahead", "请便。", "Go ahead."),
    ("i don't mind", "我不介意。", "I don't mind."),
    ("i'm not running late|i am not running late", "我不会迟到。", "I won't be late."),

    # Idioms, reactions and emotional register
    ("it's a no-brainer|it's an easy decision", "这还用想吗？", "Does this even need thought?"),
    ("easier said than done", "说起来容易，做起来难。", "It's easy to say but hard to do."),
    ("so far so good", "到目前为止还不错。", "Things are going well so far."),
    ("it costs an arm and a leg|it cost a fortune|it costs a fortune", "贵得要命！", "It's terribly expensive!"),
    ("it's raining cats and dogs|it's chucking it down|it's pouring down", "外面下着倾盆大雨。", "It's pouring outside."),
    ("fingers crossed|keep your fingers crossed", "希望一切顺利！", "I hope everything goes well!"),
    ("hang in there|keep your chin up", "坚持住！", "Keep going!"),
    ("you've got this|you got this|you can do it", "你一定行的！", "You can definitely do it!"),
    ("i've got your back|i've got your six", "我会支持你的。", "I'll support you."),
    ("i'm all ears|i'm listening", "我在听，你说吧。", "I'm listening. Go ahead."),
    ("you nailed it", "你做得太棒了！", "You did a great job!"),
    ("you're pulling my leg|you're joking|you're kidding", "你在开玩笑吧。", "You must be joking."),
    ("are you kidding|are you kidding me|are you having a laugh|are you joking", "你在开玩笑吗？", "Are you joking?"),
    ("you've got to be kidding me|you gotta be kidding me", "你不是在开玩笑吧！", "You must be joking!"),
    ("i'm just kidding|just kidding|only joking|i'm only joking", "我只是开个玩笑。", "I'm only joking."),
    ("don't get me wrong", "别误会我。", "Don't misunderstand me."),
    ("you took the words right out of my mouth", "我正想这么说。", "I was just about to say that."),
    ("i couldn't agree more|i could not agree more", "我完全同意。", "I completely agree."),
    ("i don't buy it|i'm not buying it", "我不信。", "I don't believe it."),
    ("beats me|i have no clue|i haven't got a clue|i have no idea", "我不知道。", "I don't know."),
    ("i'm beat|i'm knackered|i'm exhausted", "我累坏了。", "I'm exhausted."),
    ("i'm starving|i'm famished", "我饿坏了。", "I'm extremely hungry."),
    ("i'm feeling under the weather|i'm under the weather", "我有点不舒服。", "I feel a little unwell."),
    ("i'm over the moon|i'm chuffed to bits", "我高兴坏了！", "I'm extremely happy!"),
    ("i'm fed up|i've had enough", "我受够了！", "I've had enough!"),
    ("i'm gutted|i'm so disappointed", "我太失望了。", "I'm so disappointed."),
    ("i'm freaking out", "我慌了！", "I'm panicking!"),
    ("what a relief|that's a relief", "这下我就放心了。", "Now I can relax."),
    ("that sucks|what a bummer", "真倒霉。", "That's really unlucky."),
    ("that's awesome|that's brilliant|that's amazing", "太棒了！", "That's fantastic!"),
    ("i can't wait|i cannot wait", "我都等不及了！", "I can't wait any longer!"),
    ("i can't believe it|i can hardly believe it", "我简直不敢相信！", "I can hardly believe it!"),
    ("i miss you|i missed you|i've missed you", "我想你了。", "I miss you."),
    ("i miss you so much|i really miss you|i missed you so much|i really missed you|i've missed you so much", "我好想你啊！", "I miss you so much!"),
    ("don't take it personally|do not take it personally", "别往心里去。", "Don't take it to heart."),
    ("can i take a rain check|could i take a rain check", "可以改天吗？", "Could we do it another day?"),
    ("i didn't catch what you said|i couldn't hear what you said", "我没听清你说的话。", "I didn't hear you clearly."),
    ("i love you", "我爱你。", "I love you."),
    ("i love you too", "我也爱你。", "I also love you."),
    ("i like you", "我喜欢你。", "I like you."),
    ("i'm worried about you|i worry about you", "我很担心你。", "I'm very worried about you."),
    ("i was worried about you", "我刚才很担心你。", "I was very worried about you just now."),
    ("don't worry about me|don't worry about me anymore", "别为我担心了。", "Don't worry about me."),
    ("he's not my friend|he isn't my friend|he is not my friend", "他不是我朋友。", "He isn't my friend."),
    ("she's not my friend|she isn't my friend|she is not my friend", "她不是我朋友。", "She isn't my friend."),
    ("why did you lie to me|why'd you lie to me", "你为什么要骗我？", "Why did you deceive me?"),
    ("don't lie to me|don't you lie to me", "别骗我。", "Don't deceive me."),
    ("mind your own business|it's none of your business", "别管闲事。", "Stay out of other people's business."),
    ("give me a break|oh give me a break", "饶了我吧！", "Give me a break!"),
    ("as if|yeah right as if", "怎么可能！", "How could that be possible!"),
)

_EXACT = {variant: (zh, en) for variants, zh, en in _LINES for variant in variants.split("|")}

# Short replies can mean different things in adjacent turns. These cues are
# deliberately narrow. Never assume the speaker's tone from punctuation alone.
_FOOD = re.compile(r"\b(?:eating|dessert|slice|icing|frosting|chocolate|bakery|plate|baked|for pudding|cake|menu)\b")
_PERMISSION = re.compile(r"(?:do|would) you mind if (?:i|we) [^.!?]+")
_TRANSPORT = re.compile(r"(?:do you |you )?(?:want|need) a (?:ride|lift)(?: (?:home|to [^.!?]+))?")
_OFFER = re.compile(r"(?:would you like|do you want|can i get you|want|need|do you need) "
                    r"(?:(?:any|some|a|another|more) )?(?:tea|coffee|water|help|hand|drink|anything|something to eat)"
                    r"(?: else| to drink| with that)?")
_INVITATION = re.compile(r"(?:do you (?:want to|wanna)|wanna|shall we|let's|how about|are you (?:coming|in|up for))\b")
_SETBACK = re.compile(r"(?:we|i|you) (?:just )?(?:missed the last (?:train|bus)|lost (?:the|our|my) keys|got fired)|"
                      r"(?:the|our) (?:train|flight) (?:has been|was|is) cancel(?:l)?ed|the car broke down")
_HELP = re.compile(r"(?:can|could|would|will) you (please )?(?:give|lend) (me|us) a hand"
                   r"(?: (here|with this|with that))?(?:,? (please))?")
_CAKE = re.compile(r"(?:it(?:'s| is)|that(?:'s| is)|this is) (?:just )?a piece of cake|(?:a )?piece of cake")
_PREFIX = {
    "hey": ("嘿", "Hey"), "well": ("嗯", "Well"), "okay": ("好", "Okay"),
    "sorry": ("对不起", "Sorry"), "i'm sorry": ("对不起", "I'm sorry"),
    "tom": ("汤姆", "Tom"), "harry": ("哈利", "Harry"), "alex": ("亚历克斯", "Alex"),
    "john": ("约翰", "John"), "lucy": ("露西", "Lucy"), "mike": ("迈克", "Mike"),
    "mum": ("妈", "Mum"), "mom": ("妈", "Mom"), "dad": ("爸", "Dad"),
}


def _reading(text, previous, question):
    if _CAKE.fullmatch(text):
        if question:
            return None
        if _FOOD.search(previous) or previous in ("what's that", "what is that", "what's this", "what is this"):
            return "这是一块蛋糕。", "This is a piece of cake."
        if text == "a piece of cake" and not re.search(r"\b(?:hard|difficult|easy)\b", previous):
            return None
        return "这太简单了！", "This is so easy!"

    help_request = _HELP.fullmatch(text)
    if help_request:
        polite, person, detail, please = help_request.groups()
        zh = "我们" if person == "us" else "我"
        extra = {"here": "在这儿", "with this": "处理这件事", "with that": "处理那件事"}
        action = f"帮{zh}" + (extra[detail] if detail else "一下")
        if detail == "here":
            action = f"在这儿帮{zh}一下"
        ending = " " + detail if detail else " for a moment"
        if polite or please:
            return f"能麻烦你{action}吗？", f"Could I trouble you to help {person}{ending}?"
        return f"你能{action}吗？", f"Can you help {person}{ending}?"

    if not question:
        # A negative answer can grant permission or decline an offer.
        # The same words without a matching question stay with the model.
        if _PERMISSION.fullmatch(previous) and text in ("no", "not at all", "no, go ahead", "no, not at all"):
            return "不介意。", "I don't mind."
        if _TRANSPORT.fullmatch(previous):
            if text in ("yes", "please", "yes, please", "that would be great", "sure, thanks"):
                return "好啊，麻烦你了。", "Yes, thanks for the trouble."
            if text in ("no", "no, thanks", "i'm good", "i'm good, thanks"):
                return "不用了，谢谢。", "No, thank you."
        if text in ("yeah", "yep", "yes") and _OFFER.fullmatch(previous):
            return "好啊。", "Yes, please."
        if text in ("i'm good", "i'm fine", "i'm good, thanks", "i'm good, thank you"):
            if _OFFER.fullmatch(previous):
                return "不用了，谢谢。", "No, thank you."
            if previous in ("how are you", "how are you doing", "are you okay", "are you all right", "you okay", "you all right"):
                thanks = text.endswith(("thanks", "thank you"))
                return ("我很好，谢谢。", "I'm fine, thank you.") if thanks else ("我很好。", "I'm fine.")
        if text in ("i'm down", "i'm in") and _INVITATION.match(previous):
            return "我也参加。", "I'll join in too."
        if text in ("oh great", "oh, great", "great", "just great", "fantastic", "brilliant", "great, just what i needed"):
            if _SETBACK.fullmatch(previous):
                return "这下可好了！", "Well, this is just great!"
        if text in ("[sarcastically] great", "(sarcastically) great"):
            return "这下可好了！", "Well, this is just great!"
        if text in ("yeah, right", "yeah right") and previous in ("i can fly", "money grows on trees"):
            return "我才不信呢。", "I don't believe that."
        if text == "break a leg" and re.search(r"\b(?:stage|audition|opening night|performance|performing)\b", previous):
            return "祝你演出顺利！", "I hope your performance goes well!"
        if text in ("i don't buy it", "i'm not buying it") and re.search(r"\b(?:price|buy|shop|store|sell|cost)\b", previous):
            return None

    result = _EXACT.get(text)
    if question and result and not result[0].endswith("？"):
        return None
    return result


def _normalize(phrase):
    return " ".join(phrase.replace("’", "'").casefold().split()).rstrip(".!?…").strip()


# An isolated pronoun followed by an ellipsis is unfinished. Giving it to
# the sentence model can turn a hesitation into several invented clauses.
_TRAILING_OFF = {
    "i": "我", "you": "你", "he": "他", "she": "她", "we": "我们",
    "they": "他们", "it": "它", "um": "嗯", "uh": "呃",
    "oh": "哦", "okay": "好", "ok": "好", "yeah": "嗯",
}


def interpret(english: str, previous: str = "") -> tuple[str, str] | None:
    """Return Mandarin and its English reading, or defer the entire sentence."""
    fragment = re.fullmatch(r"([a-z]+)\s*(?:\.{3}|…+)", english.strip(), re.I)
    if fragment and (word := _TRAILING_OFF.get(fragment[1].casefold())):
        return word + "……", fragment[1].capitalize() + "…"

    text = _normalize(english)
    question = "?" in english.rstrip()[-3:]
    context = _normalize(previous)
    result = _reading(text, context, question)
    if result is None:
        prefix, separator, rest = text.partition(", ")
        if not separator or prefix not in _PREFIX:
            return None
        result = _reading(rest, context, question)
        if result is None:
            return None
        zh, en = result
        if not en.startswith(("I ", "I'", "I.")):
            en = en[0].lower() + en[1:]
        intro, literal = _PREFIX[prefix]
        result = f"{intro}，{zh}", f"{literal}, {en}"
    zh, en = result
    if english.rstrip().endswith("!") and zh.endswith("。"):
        return zh[:-1] + "！", en[:-1] + "!"
    return result
