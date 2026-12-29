import Foundation

/// The source ranges identify an occurrence. The labels also carry nearby punctuation
/// so the view can wrap the two rows as one unit without changing the dictionary key.
struct NaturalToken: Identifiable {
    let word: CaptionWord
    let characters: String
    let pinyin: String
    var id: Int { word.id }

    var hasDefinition: Bool {
        guard let meaning = word.meanings.first else { return false }
        return !meaning.isEmpty && meaning != word.characters
    }
}

struct NaturalStep {
    let word: CaptionWord
    let milliseconds: Int
}

struct NaturalWords {
    let tokens: [NaturalToken]
    let initial: CaptionWord?
    let steps: [NaturalStep]

    init(caption: Caption, words: [CaptionWord]) {
        let characters = Self.labels(caption.chinese, ranges: words.map(\.characterRange))
        let readings = Self.labels(caption.pinyin, ranges: words.map(\.pinyinRange))
        // Missing or inconsistent ranges are possible on migrated captions.
        // The caller keeps both original text lines intact in that case.
        tokens = words.indices.compactMap { index in
            guard characters.count == words.count, readings.count == words.count else { return nil }
            return NaturalToken(word: words[index], characters: characters[index], pinyin: readings[index])
        }
        let known = tokens.filter(\.hasDefinition).map(\.word)
        initial = known.last { $0.characters.count > 1 } ?? known.first

        // Only the phrase duration is measured. Pace Mandarin in reading order
        // after receipt, without asserting word alignment to a translated utterance.
        let weights = known.map { max(1, $0.pinyin.split(separator: " ").count) }
        let total = max(1, weights.reduce(0, +))
        let duration = caption.speechDurationMs ?? 0
        steps = zip(known, weights).map { word, weight in
            let share = duration > 0 ? Double(duration) * Double(weight) / Double(total) : 520
            return NaturalStep(word: word, milliseconds: Int(min(1100, max(200, share)).rounded()))
        }
    }

    private static func labels(_ text: String, ranges: [NSRange?]) -> [String] {
        var labels: [String] = []
        var start = text.startIndex
        var end = start
        for span in ranges {
            guard let span, let range = Range(span, in: text),
                  !range.isEmpty, range.lowerBound >= end else { return [] }
            if end != text.startIndex {
                // Opening quotes belong to the following word, even after a comma.
                let split = text[end..<range.lowerBound].firstIndex { "“‘「『《（(【[".contains($0) }
                    ?? range.lowerBound
                labels.append(text[start..<split].trimmingCharacters(in: .whitespacesAndNewlines))
                start = split
            }
            end = range.upperBound
        }
        if !ranges.isEmpty {
            labels.append(text[start...].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return labels
    }
}
