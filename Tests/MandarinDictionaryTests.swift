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
        let drink = try await words("你想喝杯咖啡吗？", "Nǐ xiǎng hē bēi kā fēi ma？", "Would you like a cup of coffee?")
        precondition(drink.contains { $0.pinyin == "kā fēi" && $0.meanings.first == "coffee" })
        precondition(drink.last?.meanings.first?.contains("question") == true)
        let mixed = try await words("Wi-Fi密码在电视上。20.5元，8:30。",
                                    "Wi-Fi mì mǎ zài diàn shì shàng。20.5 yuán，8:30。", "Wi-Fi password")
        precondition(mixed.map(\.characters) == ["Wi-Fi", "密码", "在", "电视", "上", "20.5", "元", "8:30"])
        precondition(mixed[1].meanings.first == "password" && mixed[1].pinyin == "mì mǎ")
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
        precondition(empty.isEmpty)
        let noDB = MandarinDictionary(url: url.deletingLastPathComponent().appendingPathComponent("missing.sqlite3"))
        do {
            _ = try await noDB.words(for: Caption(english: "", chinese: "你", pinyin: "nǐ", lagMs: 0))
            preconditionFailure("Expected failure for missing dictionary")
        } catch MandarinDictionary.LookupError.unavailable {}
        print("Dictionary lookup, word ranges, alternate readings, grammar, mixed scripts and fallback passed")
    }
}
