import Foundation
import NaturalLanguage
import SQLite3

/// Ranges refer to the original caption, even when the same word occurs twice.
struct CaptionWord: Identifiable, Sendable {
    let characters: String
    let pinyin: String
    let meanings: [String]
    let characterRange: NSRange
    let pinyinRange: NSRange?
    var id: Int { characterRange.location }
}

/// One completed request. Missing words indicate a lookup failure, while an
/// empty array means the lookup succeeded on text with no dictionary tokens.
struct CaptionStudy {
    private let id: UUID
    let words: [CaptionWord]?
    let order: String?

    init(caption: Caption, dictionary: MandarinDictionary = .shared) async {
        id = caption.id
        words = try? await dictionary.words(for: caption)
        order = words.flatMap(StudyGloss.wordOrder)
    }

    func matching(_ captionID: UUID?) -> Self? {
        id == captionID ? self : nil
    }
}

/// The dictionary is independent of the speech worker so it also works for saved text.
/// Keep SQLite and the tokenizer on a separate executor, away from the drawing thread.
actor MandarinDictionary {
    static let shared = MandarinDictionary(url: Bundle.main.url(forResource: "Dictionary", withExtension: "sqlite3"))
    enum LookupError: Error { case unavailable }

    private let url: URL?
    private var database: OpaquePointer?
    private var lookup: OpaquePointer?
    private let tokenizer = NLTokenizer(unit: .word)

    init(url: URL?) {
        self.url = url
        tokenizer.setLanguage(.simplifiedChinese)
    }

    deinit {
        sqlite3_finalize(lookup)
        sqlite3_close(database)
    }

    private func open() throws {
        if lookup != nil { return }
        guard let url else { throw LookupError.unavailable }
        var handle: OpaquePointer?
        let sql = "SELECT pinyin, gloss FROM entries WHERE word = ?1 ORDER BY rowid"
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(handle, sql, -1, &lookup, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            throw LookupError.unavailable
        }
        database = handle
    }

    private struct Entry {
        let reading: String
        let meanings: [String]
    }

    private func entries(_ word: String) throws -> [Entry] {
        guard let lookup else { throw LookupError.unavailable }
        defer { sqlite3_reset(lookup); sqlite3_clear_bindings(lookup) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(lookup, 1, word, -1, transient) == SQLITE_OK else {
            throw LookupError.unavailable
        }
        var rows: [Entry] = []
        while true {
            switch sqlite3_step(lookup) {
            case SQLITE_DONE: return rows
            case SQLITE_ROW:
                guard let reading = sqlite3_column_text(lookup, 0),
                      let gloss = sqlite3_column_text(lookup, 1) else { continue }
                rows.append(Entry(reading: String(cString: reading),
                                  meanings: String(cString: gloss).components(separatedBy: " / ")))
            default: throw LookupError.unavailable
            }
        }
    }

    // Keep identifiers, times and decimal numbers intact. Never look them up as Han.
    private static let parts = try! NSRegularExpression(
        pattern: #"(\p{Han}+)|[\p{L}\p{M}\p{N}&&[^\p{Han}]]+(?:[.:'’\-][\p{L}\p{M}\p{N}&&[^\p{Han}]]+)*"#)
    private static func parts(in text: String) -> [NSTextCheckingResult] {
        parts.matches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    func words(for caption: Caption) throws -> [CaptionWord] {
        try open()
        // The shared tokenizer otherwise keeps the last lookup after the caption clears.
        defer { tokenizer.string = nil }
        let text = caption.chinese
        let pinyin = caption.pinyin as NSString
        let pieces = Self.parts(in: text)
        let sentence = " " + caption.english.lowercased().split(whereSeparator: { !$0.isLetter }).joined(separator: " ") + " "
        let syllables = Self.parts(in: caption.pinyin)
        var offset = 0
        var result: [CaptionWord] = []

        // If old or edited text has inconsistent spacing, use dictionary readings
        // rather than shifting every subsequent word by one syllable.
        func count(using contractions: NSRegularExpression) -> Int {
            pieces.reduce(0) { n, piece in
                let surface = (text as NSString).substring(with: piece.range)
                return n + (piece.range(at: 1).location == NSNotFound ? 1 : Self.syllableCount(surface, contractions))
            }
        }
        // Older saved sessions still say shì er and diǎn er as two syllables.
        var contractions = Self.erhua
        var aligned = count(using: contractions) == syllables.count
        if !aligned && (text.contains("事儿") || text.contains("点儿")) {
            contractions = Self.legacyErhua
            aligned = count(using: contractions) == syllables.count
        }
        for piece in pieces {
            try Task.checkCancellation()
            let surface = (text as NSString).substring(with: piece.range)
            if piece.range(at: 1).location == NSNotFound {
                let span = aligned && offset < syllables.count ? syllables[offset].range : nil
                result.append(CaptionWord(characters: surface, pinyin: "", meanings: [surface],
                                          characterRange: piece.range, pinyinRange: span))
                offset += 1
                continue
            }
            tokenizer.string = surface
            let startOfRun = result.count
            let range = surface.startIndex..<surface.endIndex
            var boundaries = Set(tokenizer.tokens(for: range).flatMap { [$0.lowerBound, $0.upperBound] })
            boundaries.insert(range.upperBound)
            // Preserve contracted 儿 and fixed expressions such as 不用谢. Splitting
            // 不用 into "not" and "use" is misleading when declining an offer.
            for found in Self.expressions.matches(in: surface, range: NSRange(range, in: surface)) {
                guard let word = Range(found.range, in: surface) else { continue }
                boundaries = boundaries.filter { !word.contains($0) }
                boundaries.insert(word.lowerBound)
                boundaries.insert(word.upperBound)
            }
            var index = surface.startIndex
            // NaturalLanguage provides preferred boundaries. Keep skipped characters
            // and break unknown compounds down into smaller dictionary entries.
            for end in boundaries.sorted() {
                while index < end {
                    try Task.checkCancellation()
                    var next = surface.index(index, offsetBy: 12, limitedBy: end) ?? end
                    var rows: [Entry] = []
                    while next > index {
                        let candidate = String(surface[index..<next])
                        let spokenWords = candidate == "的话" && surface[..<index].hasSuffix("说")
                        if !spokenWords && !Self.split.contains(candidate) { rows = try entries(candidate) }
                        if !rows.isEmpty || surface.index(after: index) == next { break }
                        next = surface.index(before: next)
                    }
                    let word = String(surface[index..<next])
                    let length = Self.syllableCount(word, contractions)
                    var span: NSRange?
                    if aligned && offset + length <= syllables.count {
                        span = NSUnionRange(syllables[offset].range, syllables[offset + length - 1].range)
                    }
                    let displayed = span.map { pinyin.substring(with: $0).lowercased() }
                    let reading = displayed ?? rows.first?.reading ?? ""
                    let explanation = StudyGloss.explain(word, reading: reading, sentence: sentence,
                                                         before: result[startOfRun...], after: surface[next...])
                    let meanings = Self.meanings(reading: reading, rows: rows, sentence: sentence, explanation: explanation)
                    let relative = NSRange(index..<next, in: surface)
                    let range = NSRange(location: piece.range.location + relative.location, length: relative.length)
                    result.append(CaptionWord(characters: word, pinyin: reading, meanings: meanings,
                                              characterRange: range, pinyinRange: span))
                    offset += length
                    index = next
                }
            }
        }
        return result
    }

    // These sequences sometimes appear as one token even though the demonstrative
    // and measure word, or pronoun and modal, have separate roles.
    private static let split: Set<String> = ["我会", "你会", "他会", "她会", "这部", "那部", "这张", "那张"]

    private static let legacyErhua = try! NSRegularExpression(pattern: "哪儿|这儿|那儿|一会儿")
    private static let erhua = try! NSRegularExpression(pattern: legacyErhua.pattern + "|事儿|点儿")
    private static let expressions = try! NSRegularExpression(
        pattern: "没事儿|(?:有一?|一|差|快|早)点儿|" + erhua.pattern + "|不用谢|不客气|不用|好久不见|没关系|早上好")

    private static func syllableCount(_ word: String, _ contractions: NSRegularExpression) -> Int {
        // Match the worker's contractions, e.g. 哪儿 = nǎr but 女儿 = nǚ ér.
        guard word.contains("儿") else { return word.count }
        return word.count - contractions.numberOfMatches(in: word, range: NSRange(word.startIndex..., in: word))
    }

    private static func meanings(reading: String, rows: [Entry], sentence: String, explanation: String?) -> [String] {
        // Most words match exactly. Only fold accents when no exact reading exists.
        var matches = rows.filter { $0.reading == reading }
        if matches.isEmpty {
            matches = rows.filter {
                $0.reading.compare(reading, options: [.diacriticInsensitive, .caseInsensitive]) == .orderedSame
            }
        }
        if matches.isEmpty { matches = rows }
        let senses = matches.flatMap(\.meanings)
        // Prefer a concise sense echoed by the spoken English when one is available.
        let first = explanation ?? senses.first { sense in
            let phrase = sense.lowercased()
            let base = phrase.hasPrefix("to ") ? String(phrase.dropFirst(3)) : phrase
            return base.count >= 3 && base.count <= 32 && sentence.contains(" \(base) ")
        }
        var seen = Set(first?.lowercased().components(separatedBy: " / ") ?? [])
        return [first].compactMap { $0 } + senses.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}
