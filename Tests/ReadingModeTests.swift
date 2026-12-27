import Foundation

@main
enum ReadingModeTests {
    static func checkCaptionLanguages() throws {
        for language: String? in ["ko", "en", nil] {
            var payload: [String: Any] = [
                "type": "caption", "english": "It's up to you.", "chinese": "你决定吧。",
                "pinyin": "Nǐ jué dìng ba。", "lagMs": 360, "literal": "You decide."
            ]
            payload["sourceLanguage"] = language
            let data = try JSONSerialization.data(withJSONObject: payload)
            guard case .caption(let caption) = try JSONDecoder().decode(WorkerEvent.self, from: data) else {
                preconditionFailure("Expected a caption")
            }
            precondition(caption.sourceLanguage == language)
            let mandarin = "Nǐ jué dìng ba。\n你决定吧。"
            let withEnglish = mandarin + "\nIt's up to you."
            precondition(ReadingMode.immersion.copyText(caption, revealed: nil) == mandarin)
            precondition(ReadingMode.immersion.copyText(caption, revealed: caption.id) == withEnglish)
            precondition(ReadingMode.natural.copyText(caption, revealed: nil) == withEnglish)
            precondition(ReadingMode.learning.copyText(caption, revealed: nil) == withEnglish + "\nLiteral meaning — You decide.")
        }
    }

    static func main() throws {
        try checkCaptionLanguages()
        let first = Caption(english: "I'm running late.", chinese: "我快迟到了。",
                            pinyin: "Wǒ kuài chí dào le。", lagMs: 200, literal: "I'm about to be late.")
        let next = Caption(english: "It's up to you.", chinese: "你决定吧。",
                           pinyin: "Nǐ jué dìng ba。", lagMs: 200)
        let mode = ReadingMode.immersion
        precondition(ReadingMode.initial == .learning)
        precondition(!mode.dictionaryVisible(learning: true, natural: true))
        precondition(ReadingMode.learning.dictionaryVisible(learning: true, natural: false))
        precondition(!ReadingMode.natural.dictionaryVisible(learning: true, natural: false))
        precondition(!mode.englishVisible(enabled: true, caption: first.id, revealed: nil))
        precondition(mode.englishVisible(enabled: false, caption: first.id, revealed: first.id))
        precondition(!mode.englishVisible(enabled: true, caption: next.id, revealed: first.id))
        precondition(!mode.copyText(next, revealed: first.id).contains(next.english))
        precondition(mode.copyText(first, revealed: first.id).hasSuffix(first.english))
        precondition(ReadingMode.learning.copyText(first, revealed: nil).hasSuffix(first.literal!))
        precondition(ReadingMode.natural.copyText(first, revealed: nil).hasSuffix(first.english))
        print("Korean, English and legacy captions, modes, dictionary visibility, reveal and clipboard checks passed")
    }
}
