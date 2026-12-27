import Foundation

@main
enum ReadingModeTests {
    static func main() {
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
        print("Default mode, dictionary visibility, per-line reveal and clipboard checks passed")
    }
}
