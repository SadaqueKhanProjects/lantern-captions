import Foundation

@main enum MandarinDictionaryTests {
    static func main() {
        // Drive the command-line test with libdispatch. The async main run loop
        // can stall in unoptimised Swift builds under Rosetta.
        Task.detached {
            do {
                try await test()
                exit(0)
            } catch {
                fatalError("Dictionary tests failed: \(error)")
            }
        }
        dispatchMain()
    }

    static func test() async throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let dictionary = MandarinDictionary(url: url)
        func words(_ chinese: String, _ reading: String, _ english: String = "") async throws -> [CaptionWord] {
            let caption = Caption(english: english, chinese: chinese, pinyin: reading, lagMs: 0)
            let entries = try await dictionary.words(for: caption)
            for item in entries {
                precondition((chinese as NSString).substring(with: item.characterRange) == item.characters)
                if let range = item.pinyinRange, !item.pinyin.isEmpty {
                    precondition((reading as NSString).substring(with: range).lowercased() == item.pinyin)
                }
            }
            return entries
        }

        let preview = try await words("我们今天去哪里？", "Wǒ men jīn tiān qù nǎ lǐ?")
        precondition(preview.map(\.characters) == ["我们", "今天", "去", "哪里"])
        precondition(preview.map(\.pinyin) == ["wǒ men", "jīn tiān", "qù", "nǎ lǐ"])
        precondition(preview.compactMap(\.meanings.first) == ["we / us", "today", "to go", "where"])
        precondition(StudyGloss.wordOrder(preview) == "we · today · go · where")
        let caption = Caption(english: "Where are we going today?", chinese: "我们今天去哪里？",
                              pinyin: "Wǒ men jīn tiān qù nǎ lǐ?", lagMs: 0)
        let study = await CaptionStudy(caption: caption, dictionary: dictionary)
        precondition(study.matching(caption.id)?.words?.map(\.characters) == preview.map(\.characters))
        precondition(study.order == StudyGloss.wordOrder(preview))
        precondition(study.matching(UUID()) == nil && study.matching(nil) == nil)
        let unavailable = await CaptionStudy(caption: caption, dictionary: MandarinDictionary(url: nil))
        precondition(unavailable.words == nil && unavailable.order == nil)
        let late = try await words("我快迟到了。", "Wǒ kuài chí dào le。", "I'm running late.")
        precondition(late.map(\.characters) == ["我", "快", "迟到", "了"])
        precondition(late.map(\.pinyin) == ["wǒ", "kuài", "chí dào", "le"])
        precondition(late.compactMap(\.meanings.first) == ["I", "soon / about to", "to be late", "marks a change of situation"])
        precondition(late.allSatisfy { $0.pinyinRange != nil })
        precondition(StudyGloss.wordOrder(late) == "I · about to · be late · [change]")
        let easy = try await words("这太简单了！", "Zhè tài jiǎn dān le！", "It's a piece of cake!")
        precondition(StudyGloss.wordOrder(easy) == "this · so · simple · [emphasis]")
        let help = try await words("你能帮我一下吗？", "Nǐ néng bāng wǒ yī xià ma？", "Can you give me a hand?")
        precondition(help.map(\.characters) == ["你", "能", "帮", "我", "一下", "吗"])
        precondition(help[4].meanings.first?.contains("softens") == true)
        precondition(StudyGloss.wordOrder(help) == "you · can · help · me · for a moment · [question]")
        let decide = try await words("你决定吧。", "Nǐ jué dìng ba。", "It's up to you.")
        precondition(StudyGloss.wordOrder(decide) == "you · decide · [suggestion]")
        let decision = try await words("这是你的决定。", "Zhè shì nǐ de jué dìng。")
        precondition(decision.last?.meanings.first == "decision")
        let roles = try await words("你帮我，我帮你。", "Nǐ bāng wǒ， wǒ bāng nǐ。")
        precondition(StudyGloss.wordOrder(roles) == "you · help · me · I · help · you")
        for reading in ["Tā pǎo de hěn kuài。", "Tā pǎo dé hěn kuài。"] {
            let run = try await words("他跑得很快。", reading)
            precondition(StudyGloss.wordOrder(run) == "he · run · [degree] · very · fast")
        }
        for reading in ["Wǒ děi zǒu le。", "Wǒ dé zǒu le。"] {
            let leave = try await words("我得走了。", reading)
            precondition(StudyGloss.wordOrder(leave) == "I · must · leave · [change]")
        }
        let past = try await words("我看了电影。", "Wǒ kàn le diàn yǐng。", "I watched a movie.")
        precondition(StudyGloss.wordOrder(past) == "I · watch · [completed] · movie")
        let experience = try await words("我读过这本书。", "Wǒ dú guò zhè běn shū。")
        precondition(experience.contains { $0.characters == "过" && $0.meanings.first == "marks past experience" })
        let drink = try await words("你想喝杯咖啡吗？", "Nǐ xiǎng hē bēi kā fēi ma？", "Would you like a cup of coffee?")
        precondition(drink.contains { $0.pinyin == "kā fēi" && $0.meanings.first == "coffee" })
        precondition(drink.last?.meanings.first?.contains("question") == true)
        let mixed = try await words("Wi-Fi密码在电视上。20.5元，8:30。",
                                    "Wi-Fi mì mǎ zài diàn shì shàng。20.5 yuán，8:30。", "Wi-Fi password")
        precondition(mixed.map(\.characters) == ["Wi-Fi", "密码", "在", "电视", "上", "20.5", "元", "8:30"])
        precondition(mixed[1].meanings.first == "password" && mixed[1].pinyin == "mì mǎ")
        precondition(StudyGloss.wordOrder(mixed) == "Wi-Fi · password · at · television · on · 20.5 · yuan · 8:30")
        let name = try await words("Alex今天去。", "Alex jīn tiān qù。")
        precondition(StudyGloss.wordOrder(name) == "Alex · today · go")
        let address = try await words("张律师，一张票。", "Zhāng lǜ shī， yī zhāng piào。", "Lawyer Zhang, one ticket.")
        precondition(address.map(\.characters) == ["张", "律师", "一", "张", "票"])
        precondition(address.allSatisfy { $0.pinyinRange != nil })
        precondition(address[0].pinyin == "zhāng" && address[0].pinyinRange != address[3].pinyinRange)
        precondition(address[0].meanings.first == "Zhang (surname)")
        precondition(StudyGloss.wordOrder(address) == "Zhang · lawyer · one · [classifier] · ticket")
        let card = try await words("一张律师名片。", "Yī zhāng lǜ shī míng piàn。")
        precondition(card[1].meanings.first == "counting word for flat objects")
        let taught = try await words("我曾教授英语。", "Wǒ céng jiāo shòu yīng yǔ。", "I once taught English.")
        precondition(StudyGloss.wordOrder(taught) == "I · once · teach · English")
        let job = try await words("任律师一职。", "Rèn lǜ shī yī zhí。")
        precondition(job.first?.meanings.first != "Ren (surname)")
        let former = try await words("曾教授英语。", "Céng jiāo shòu yīng yǔ。")
        precondition(former.first?.meanings.first == "once")
        for (chinese, pinyin, english, order) in [
            ("曾教授。", "Zēng jiào shòu。", "Professor Zeng.", "Zeng · professor"),
            ("谢谢任律师。", "Xiè xie rén lǜ shī。", "Thank you, Lawyer Ren.", "thank you · Ren · lawyer"),
            ("金律师。", "Jīn lǜ shī。", "Lawyer Jin.", "Jin · lawyer"),
            ("金律师。", "Jīn lǜ shī。", "Attorney Kim.", "Kim · lawyer"),
            ("尹教授。", "Yǐn jiào shòu。", "Professor Yoon.", "Yoon · professor"),
            ("崔法官。", "Cuī fǎ guān。", "Judge Choi.", "Choi · judge"),
        ] {
            let title = try await words(chinese, pinyin, english)
            precondition(title.allSatisfy { $0.pinyinRange != nil })
            precondition(StudyGloss.wordOrder(title) == order)
        }
        let ask = try await words("我去问问金律师。", "Wǒ qù wèn wèn jīn lǜ shī。", "I'll ask Attorney Kim.")
        precondition(ask.contains { $0.pinyin == "jīn" && $0.meanings.first == "Kim (surname)" })
        let unknown = try await words("Alex 8:30", "Alex 8:30")
        precondition(StudyGloss.wordOrder(unknown) == nil)
        for reading in ["Méi shìr， kuài diǎnr！", "Méi shì er， kuài diǎn er！"] {
            let contracted = try await words("没事儿，快点儿！", reading)
            precondition(contracted.map(\.characters) == ["没事儿", "快点儿"])
            precondition(contracted.allSatisfy { $0.pinyinRange != nil })
            precondition(StudyGloss.wordOrder(contracted) == "it’s OK · hurry up")
        }
        let child = try await words("你女儿去哪儿了？", "Nǐ nǚ ér qù nǎr le？")
        precondition(child.contains { $0.pinyin == "nǚ ér" && $0.meanings.first == "daughter" })
        precondition(child.contains { $0.pinyin == "nǎr" && $0.meanings.first == "where" })
        precondition(child.last?.pinyin == "le")
        let thanks = try await words("不用了，谢谢。", "Bù yòng le，xiè xie。")
        precondition(thanks[0].characters == "不用" && thanks[0].meanings.first == "no need to")
        let repeatWords = try await words("还，还。", "Hái，huán。")
        precondition(repeatWords[0].meanings.first!.contains("still"))
        precondition(repeatWords[1].meanings.first!.contains("return"))
        precondition(repeatWords[0].id != repeatWords[1].id)
        let music = try await words("她喜欢听音乐。", "Tā xǐ huān tīng yīn yuè。")
        precondition(music.last?.meanings.first == "music")
        let misaligned = try await words("银行。", "Missing")
        precondition(misaligned[0].pinyin == "yín háng" && misaligned[0].pinyinRange == nil)
        let empty = try await words("……。", "……。")
        precondition(empty.isEmpty && StudyGloss.wordOrder(empty) == nil)
        try await checkNaturalWords(dictionary)
        let noDB = MandarinDictionary(url: url.deletingLastPathComponent().appendingPathComponent("missing.sqlite3"))
        do {
            _ = try await noDB.words(for: Caption(english: "", chinese: "你", pinyin: "nǐ", lagMs: 0))
            preconditionFailure("Expected failure for missing dictionary")
        } catch MandarinDictionary.LookupError.unavailable {}
        print("Dictionary lookup, word ranges, alternate readings, grammar, mixed scripts, Natural pacing and fallback passed")
    }

    static func checkNaturalWords(_ dictionary: MandarinDictionary) async throws {
        func display(_ text: String, _ pinyin: String, duration: Int? = nil) async throws -> NaturalWords {
            var payload: [String: Any] = ["english": "", "chinese": text, "pinyin": pinyin, "lagMs": 250]
            payload["speechDurationMs"] = duration
            let data = try JSONSerialization.data(withJSONObject: payload)
            let caption = try JSONDecoder().decode(Caption.self, from: data)
            return NaturalWords(caption: caption, words: try await dictionary.words(for: caption))
        }

        let preview = try await display("我们快迟到了。", "Wǒ men kuài chí dào le。", duration: 3000)
        precondition(preview.tokens.map(\.characters) == ["我们", "快", "迟到", "了。"])
        precondition(preview.tokens.map(\.pinyin) == ["Wǒ men", "kuài", "chí dào", "le。"])
        precondition(preview.initial?.characters == "迟到")
        precondition(preview.steps.map(\.word.id) == preview.tokens.map(\.id))
        precondition(preview.steps.map(\.milliseconds) == [1000, 500, 1000, 500])

        let fast = try await display("我们快迟到了。", "Wǒ men kuài chí dào le。", duration: 1200)
        precondition(fast.steps.map(\.milliseconds) == [400, 200, 400, 200])

        let mixed = try await display("Alex说：“没事儿，快点儿！”", "Alex shuō：“méi shìr， kuài diǎnr！”")
        precondition(mixed.tokens.map(\.characters) == ["Alex", "说：", "“没事儿，", "快点儿！”"])
        precondition(mixed.tokens.map(\.pinyin) == ["Alex", "shuō：", "“méi shìr，", "kuài diǎnr！”"])
        precondition(mixed.steps.map(\.word.characters) == ["说", "没事儿", "快点儿"])
        precondition(mixed.steps.allSatisfy { $0.milliseconds == 520 })

        let repeated = try await display("还，还。", "Hái，huán。", duration: 220)
        precondition(repeated.steps.map(\.word.id) == [0, 2])
        precondition(repeated.steps.allSatisfy { $0.milliseconds == 200 })
        let slow = try await display("哪儿？", "Nǎr?", duration: 7000)
        precondition(slow.steps.map(\.milliseconds) == [1100])
        let names = try await display("Alex 8:30", "Alex 8:30")
        precondition(names.tokens.count == 2 && names.steps.isEmpty && names.initial == nil)
        let unavailable = try await display("银行。", "Missing")
        precondition(unavailable.tokens.isEmpty && unavailable.steps.isEmpty && unavailable.initial == nil)
    }
}
