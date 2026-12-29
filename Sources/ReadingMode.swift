import Foundation

extension Caption {
    var englishTranslationSource: String? {
        switch sourceLanguage {
        case "ko": return "Korean"
        case "zh": return "Mandarin"
        default: return nil
        }
    }
}

enum ReadingMode: String, CaseIterable {
    case natural = "Natural"
    case learning = "Learning"
    case immersion = "Immersion"

    static let preference = "readingMode"
    static let initial = ReadingMode.learning

    var help: String {
        switch self {
        case .natural: return "Follow Mandarin words and click one to hold its meaning while listening."
        case .learning: return "Study the meaning, word order and dictionary alongside the dialogue."
        case .immersion: return "Read only Mandarin and pinyin. Reveal one English line at a time."
        }
    }

    var icon: String {
        switch self {
        case .natural: return "bubble.left"
        case .learning: return "book"
        case .immersion: return "ear"
        }
    }

    func dictionaryVisible(learning: Bool, natural: Bool) -> Bool {
        switch self {
        case .natural: return natural
        case .learning: return learning
        case .immersion: return false
        }
    }

    /// Natural aligns words in the caption itself. Learning can show a word
    /// order note even when the sidebar is hidden.
    func needsDictionary(sidebar: Bool, english: Bool) -> Bool {
        switch self {
        case .learning: return sidebar || english
        case .natural: return true
        case .immersion: return false
        }
    }

    func englishVisible(enabled: Bool, caption: UUID, revealed: UUID?) -> Bool {
        self == .immersion ? revealed == caption : enabled
    }

    func copyText(_ line: Caption, revealed: UUID?) -> String {
        var fields = [line.pinyin, line.chinese]
        if self != .immersion || revealed == line.id { fields.append(line.english) }
        if self == .learning, let literal = line.literal { fields.append("Literal meaning — \(literal)") }
        return fields.joined(separator: "\n")
    }
}
