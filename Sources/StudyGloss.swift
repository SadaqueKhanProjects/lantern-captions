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
        "吗": Note.question.rawValue, "呢": Note.response.rawValue, "吧": Note.suggestion.rawValue,
        "啊": Note.emphasis.rawValue, "呀": Note.emphasis.rawValue, "被": Note.passive.rawValue,
        "迟到": "to be late", "快要": "about to / soon", "快点": "hurry up", "快点儿": "hurry up",
        "简单": "simple / easy", "帮": "to help", "点儿": "a little", "马上": "right away",
        "出发": "to set off", "着急": "to be in a hurry / anxious", "不错": "not bad / pretty good",
        "没事": "it’s OK / no problem", "没事儿": "it’s OK / no problem", "事儿": "thing / matter",
        "后": "after / behind", "前": "before / in front", "下": "under / down / next", "里": "inside",
        "本": "counting word for books / origin", "次": "time / occurrence", "件": "counting word for things or clothes",
        "过去": "the past / to go over", "清": "clear / clearly", "事": "thing / event", "对面": "across from",
        "车站": "station / bus stop", "发生": "to happen", "刚才": "just now",
        "电视": "television / TV", "电影": "movie / film", "火车": "train", "书": "book", "话": "speech / words"
    ]

    // A grammar note has a full explanation for the dictionary and a short
    // bracketed label (its case name) for the word-by-word line.
    private enum Note: String {
        case change = "marks a change of situation"
        case completed = "marks a completed action"
        case aspect = "marks completion or a change"
        case emphasis = "adds emphasis or feeling"
        case question = "marks a yes-or-no question"
        case response = "asks back or adds emphasis"
        case suggestion = "softens a suggestion or request"
        case confirmation = "asks for agreement"
        case link = "links a description or owner to a noun"
        case manner = "marks how an action is done"
        case degree = "introduces how well or to what extent"
        case experience = "marks past experience"
        case object = "introduces the object of an action"
        case passive = "marks a passive action"
        case ongoing = "marks an ongoing state"
        case progressive = "marks an action in progress"
    }

    private static let objects = ["我": "me", "我们": "us", "他": "him", "她": "her", "他们": "them", "她们": "them"]
    private static let takesObject: Set<String> = [
        "帮", "给", "让", "请", "等", "找", "问", "跟", "陪", "告诉", "看见", "认识", "相信", "爱", "喜欢"
    ]
    private static let soon = "soon / about to"

    // The dictionary omits surname entries. Require a familiar name and title
    // in direct address so 一张律师名片 still starts with a counting word.
    private static let surnames = Set(
        "白高方王黄朱林金钱马石江宋丁周吴李陈张刘赵孙杨许徐郑何任戴梁邓冯蔡陆魏严郭罗沈姚曾崔尹".map(String.init))
    private static let titles = [
        "老师": "teacher", "医生": "doctor", "律师": "attorney", "法官": "judge", "教授": "professor",
        "警官": "detective", "主任": "director", "经理": "manager", "总监": "director"
    ]
    private static let koreanNames = ["金": "Kim", "崔": "Choi", "尹": "Yoon"]

    private static func surname(_ word: String, reading: String, sentence: String,
                                previous: String, after: Substring) -> String? {
        guard surnames.contains(word), let role = titles[String(after.prefix(2))], !reading.isEmpty,
              word != "曾" || reading == "zēng", word != "任" || reading == "rén" else { return nil }
        // A Korean title can also follow a verb, as in 我去问问金律师.
        // Keep the spoken name in English and the Mandarin reading in pinyin.
        let addressed = ["", "请问", "谢谢", "麻烦", "您好", "你好"].contains(previous)
        if addressed || previous == "问" || previous == "问问",
           let name = koreanNames[word], sentence.contains(" \(role) \(name.lowercased()) ") {
            return name
        }
        guard addressed else { return nil }
        return reading.folding(options: .diacriticInsensitive, locale: nil).capitalized
    }

    // Only inspect the adjacent run of Chinese. A preceding clause or another
    // occurrence of the same character can have a different grammatical role.
    static func explain(_ word: String, reading: String, sentence: String,
                        before: ArraySlice<CaptionWord>, after: Substring) -> String? {
        let previous = before.last?.characters ?? ""
        let prior = before.dropLast().last?.characters ?? ""
        if let name = surname(word, reading: reading, sentence: sentence, previous: previous, after: after) {
            return "\(name) (surname)"
        }
        if takesObject.contains(previous), let object = objects[word] { return object }
        switch (word, reading) {
        case ("我", _) where previous.isEmpty: return "I"
        case ("快", _):
            if !["太", "很", "真", "更", "得", "不"].contains(previous),
               let end = after.prefix(6).firstIndex(of: "了"), end > after.startIndex,
               !after[end...].hasPrefix("了不起") { return soon }
            return "fast / quickly"
        case ("太", _):
            if previous == "不" { return "very" }
            return sentence.contains(" too ") ? "too" : "so / too"
        case ("一下", _):
            return after.hasPrefix("吗") || after.hasPrefix("吧")
                ? "for a moment / softens the request" : "briefly / a little"
        case ("决定", _):
            return ["的", "这个", "那个", "一个", "做出", "作出"].contains(previous) ? "decision" : "to decide"
        case ("吧", "ba") where ["对", "是", "没事", "没事儿"].contains(previous):
            return Note.confirmation.rawValue
        case ("别", "bié") where !after.isEmpty: return "don’t"
        case ("刚", _): return "just now"
        case ("到", _) where after.hasPrefix("了") || after.isEmpty: return "to arrive"
        case ("给", _) where previous == "还": return "to"
        case ("还", "hái"): return "still / also"
        case ("还", "huán"): return "to return / give back"
        case ("行", "xíng"): return "OK / to work / to go"
        case ("行", "háng"): return "row / profession"
        case ("的", "de"): return Note.link.rawValue
        case ("地", "de"): return Note.manner.rawValue
        case ("得", "de"): return Note.degree.rawValue
        case ("得", "děi"): return "must / have to"
        // Older sessions used the dictionary's default dé for both particles.
        case ("得", "dé") where ["说", "做", "跑", "走", "唱", "写", "学"].contains(previous) && !after.isEmpty:
            return Note.degree.rawValue
        case ("得", "dé") where ["我", "你", "他", "她", "我们"].contains(previous) && after.hasPrefix("走"):
            return "must / have to"
        case ("了", "le"):
            if prior == "太" || (prior == "感谢" && before.dropLast(2).last?.characters == "太") { return Note.emphasis.rawValue }
            if before.suffix(3).contains(where: { $0.meanings.first == soon || $0.characters == "快要" })
                || ["要", "得", "该"].contains(prior) || ["不用", "怎么"].contains(previous) {
                return Note.change.rawValue
            }
            if ["已经", "刚", "刚才"].contains(prior) { return Note.completed.rawValue }
            if let next = after.first, !"吗吧啊呢呀".contains(next) { return Note.completed.rawValue }
            return Note.aspect.rawValue
        case ("过", "guo"): return Note.experience.rawValue
        case ("过", "guò") where ["看", "吃", "听", "读", "去", "来", "见", "说"].contains(previous):
            return Note.experience.rawValue
        case ("把", "bǎ"): return Note.object.rawValue
        case ("着", "zhe"): return Note.ongoing.rawValue
        case ("看", "kàn"):
            if sentence.contains(" watch") { return "to watch" }
            if sentence.contains(" read") { return "to read" }
            return "to look at / watch / read"
        case ("会", "huì"):
            if sentence.contains(" will ") || sentence.contains(" ll ") { return "will" }
            return "can / will / meeting"
        case ("想", _):
            if sentence.contains(" miss ") { return "to miss" }
            if sentence.contains(" think ") { return "to think" }
            return "to want / would like"
        case ("干", "gàn"): return "to do / work"
        case ("要", "yào"):
            if sentence.contains(" cost") { return "to cost" }
            return "to want / need / be going to"
        case ("走", _):
            if ["得", "该", "要"].contains(previous) || sentence.contains(" leave ") { return "to leave" }
            return "to walk / leave"
        case ("在", _):
            if ["看电视", "看书", "看电影", "听", "说话", "吃饭", "等", "忙", "做什么"].contains(where: after.hasPrefix) {
                return Note.progressive.rawValue
            }
            return "at / in / action in progress"
        case ("上", _): return "on / up / previous"
        case ("坐", _): return "to sit / take transport"
        case ("张", _): return "counting word for flat objects"
        case ("好", "hǎo"): return "good / OK"
        default: return simple[word]
        }
    }

    /// A gloss, not a second translation. Keep the original order and show
    /// unrecognised tokens verbatim instead of dropping a name or a number.
    static func wordOrder(_ words: [CaptionWord]) -> String? {
        let parts = words.map { word -> String in
            guard let meaning = word.meanings.first, meaning != word.characters else { return word.characters }
            if let note = Note(rawValue: meaning) { return "[\(note)]" }
            if meaning == soon { return "about to" }
            if meaning.contains("counting word") { return "[classifier]" }
            // Strip alternative senses, infinitive markers and dictionary notes.
            var part = meaning.prefix { $0 != "/" && $0 != "(" && $0 != "," }.trimmingCharacters(in: .whitespaces)
            if part.hasPrefix("to ") { part.removeFirst(3) }
            guard !part.isEmpty, part.count <= 32 else { return word.characters }
            return part
        }
        guard !parts.elementsEqual(words.map(\.characters)) else { return nil }
        return parts.joined(separator: " · ")
    }
}
