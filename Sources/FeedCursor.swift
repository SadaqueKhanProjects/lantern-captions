import CoreGraphics
import Foundation

/// A nil selection follows the newest caption. An explicit ID keeps the same
/// sentence selected as captions arrive, expire, or are removed.
struct FeedCursor {
    private(set) var selection: UUID?
    private(set) var jump = 0
    var following: Bool { selection == nil }

    func active(in lines: [HistoryLine]) -> HistoryLine? {
        if let selection, let line = lines.first(where: { $0.id == selection }) { return line }
        return lines.last
    }

    mutating func study(_ id: UUID) {
        selection = id
    }

    mutating func latest() {
        selection = nil
        jump += 1
    }

    mutating func move(_ step: Int, in lines: [HistoryLine]) {
        let index = selection.flatMap { id in lines.firstIndex { $0.id == id } } ?? (lines.count - 1)
        let target = index + step
        guard lines.indices.contains(target) else { return }
        if target == lines.count - 1 { latest() }
        else {
            selection = lines[target].id
            jump += 1
        }
    }

    mutating func reconcile(in lines: [HistoryLine]) {
        guard let selection, !lines.contains(where: { $0.id == selection }) else { return }
        self.selection = lines.first?.id
        jump += 1
    }

    mutating func scroll(frames: [UUID: CGRect], height: CGFloat, first: UUID?, last: UUID?) {
        guard height > 0, let first, let last else { return }
        // Use the endpoints even when several short sentences fit on screen.
        if let end = frames[last], end.maxY <= height + 3 {
            selection = nil
        } else if let start = frames[first], start.minY >= -3 {
            selection = first
        } else if let middle = frames.first(where: { $0.value.minY <= height/2 && $0.value.maxY > height/2 }) {
            selection = middle.key
        }
    }

    static func filter(_ lines: [HistoryLine], query: String, mode: ReadingMode) -> [HistoryLine] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return lines }
        return lines.filter { line in
            if mode != .immersion { return line.matches(term) }
            return [line.caption.chinese, line.caption.pinyin].contains {
                $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }
}
