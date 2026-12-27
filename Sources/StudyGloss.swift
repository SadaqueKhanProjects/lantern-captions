import Foundation

/// Short explanations for common conversational words and particles whose first
/// dictionary sense alone can be misleading. Other senses stay available on click.
enum StudyGloss {
    private static let simple = [
        "我": "I / me", "我们": "we / us", "你": "you", "你们": "you (plural)", "您": "you (polite)",
        "他": "he / him", "她": "she / her", "它": "it", "他们": "they / them", "她们": "they / them",
        "它们": "they / them", "自己": "oneself", "谁": "who", "什么": "what", "为什么": "why",
        "哪里": "where", "哪儿": "where", "这里": "here", "这儿": "here", "那里": "there", "那儿": "there",
        "怎么": "how", "怎么样": "how about / how is it", "几": "how many", "多少": "how much / how many",
        "一会儿": "a moment", "现在": "now", "今天": "today", "明天": "tomorrow", "昨天": "yesterday",
        "这": "this", "那": "that", "这个": "this one", "那个": "that one", "是": "to be (am / is / are)",
        "有": "to have / there is", "没有": "do not have / did not", "不": "not", "没": "did not / no",
        "去": "to go", "来": "to come", "做": "to do / make", "说": "to say / speak", "听": "to listen / hear",
        "喝": "to drink", "吃": "to eat", "喜欢": "to like", "觉得": "to think / feel", "知道": "to know",
        "应该": "should", "可以": "can / may", "能": "can / be able to", "需要": "to need", "一起": "together",
        "请": "please / to invite", "给": "to give / to", "等": "to wait / and so on", "让": "to let / make",
        "也": "also", "就": "then / just", "很": "very", "都": "all / both", "已经": "already",
        "不用": "no need to", "不用谢": "you’re welcome", "不客气": "you’re welcome",
        "谢谢": "thank you", "你好": "hello", "再见": "goodbye", "对不起": "sorry", "没关系": "it’s OK",
        "个": "general counting word", "杯": "cup / a cup of", "元": "yuan (money)",
        "吗": "marks a yes-or-no question", "呢": "asks back or adds emphasis", "吧": "suggests or seeks agreement",
        "啊": "adds emphasis or feeling", "呀": "adds emphasis or feeling", "被": "marks a passive action",
        "后": "after / behind", "前": "before / in front", "下": "under / down / next", "里": "inside",
        "本": "counting word for books / origin", "次": "time / occurrence", "件": "counting word for things or clothes",
        "过去": "the past / to go over", "清": "clear / clearly", "事": "thing / event", "对面": "across from",
        "车站": "station / bus stop", "发生": "to happen", "刚才": "just now",
        "电视": "television / TV", "电影": "movie / film", "火车": "train", "书": "book", "话": "speech / words"
    ]

    static func explain(_ word: String, reading: String, sentence: String) -> String? {
        switch (word, reading) {
        case ("还", "hái"): return "still / also"
        case ("还", "huán"): return "to return / give back"
        case ("行", "xíng"): return "OK / to work / to go"
        case ("行", "háng"): return "row / profession"
        case ("的", "de"): return "links a description or owner to a noun"
        case ("地", "de"): return "marks how an action is done"
        case ("得", "de"): return "introduces how well or to what extent"
        case ("得", "děi"): return "must / have to"
        case ("了", "le"): return "marks completion or a change"
        case ("过", "guo"): return "marks past experience"
        case ("把", "bǎ"): return "introduces the object of an action"
        case ("着", "zhe"): return "marks an ongoing state"
        case ("看", "kàn"):
            if sentence.contains(" watch") { return "to watch" }
            if sentence.contains(" read") { return "to read" }
            return "to look at / watch / read"
        case ("会", "huì"): return "can / will / meeting"
        case ("想", _):
            if sentence.contains(" miss ") { return "to miss" }
            if sentence.contains(" think ") { return "to think" }
            return "to want / would like"
        case ("干", "gàn"): return "to do / work"
        case ("要", "yào"):
            if sentence.contains(" cost") { return "to cost" }
            return "to want / need / be going to"
        case ("走", _): return "to walk / leave"
        case ("在", _): return "at / in / action in progress"
        case ("上", _): return "on / up / previous"
        case ("坐", _): return "to sit / take transport"
        case ("张", _): return "counting word for flat objects"
        case ("好", "hǎo"): return "good / OK"
        default: return simple[word]
        }
    }
}
