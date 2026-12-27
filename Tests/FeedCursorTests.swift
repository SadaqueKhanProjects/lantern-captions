import Foundation

@main
enum FeedCursorTests {
    static func main() {
        let captions = [
            Caption(english: "I'm running late.", chinese: "我快迟到了。", pinyin: "Wǒ kuài chí dào le.",
                    lagMs: 500, literal: "I'm about to be late."),
            Caption(english: "It's up to you.", chinese: "你决定吧。", pinyin: "Nǐ jué dìng ba.", lagMs: 500),
            Caption(english: "It's a piece of cake.", chinese: "这太简单了！", pinyin: "Zhè tài jiǎn dān le!", lagMs: 250)
        ]
        let lines = captions.enumerated().map { HistoryLine(offset: $0.offset, caption: $0.element) }
        let a = lines[0].id, b = lines[1].id, c = lines[2].id
        var cursor = FeedCursor()
        precondition(cursor.following && cursor.active(in: []) == nil)
        precondition(cursor.active(in: lines)?.id == c)
        cursor.move(-1, in: lines)
        precondition(!cursor.following && cursor.active(in: lines)?.id == b)
        cursor.move(-1, in: lines)
        cursor.move(-1, in: lines)
        precondition(cursor.active(in: lines)?.id == a)
        cursor.move(1, in: lines)
        cursor.move(1, in: lines)
        precondition(cursor.following)
        cursor.study(b)
        cursor.reconcile(in: lines)
        precondition(cursor.active(in: lines)?.id == b)
        cursor.latest()
        precondition(cursor.following)

        func row(_ y: CGFloat, _ height: CGFloat = 150) -> CGRect {
            CGRect(x: 0, y: y, width: 300, height: height)
        }
        cursor.scroll(frames: [a: row(0), b: row(150)], height: 250, first: a, last: b)
        precondition(cursor.selection == a)
        cursor.reconcile(in: lines)
        precondition(cursor.active(in: lines)?.id == a, "New speech moved the dictionary")
        cursor.scroll(frames: [a: row(-110), b: row(40), c: row(190)], height: 250, first: a, last: c)
        precondition(cursor.selection == b)
        cursor.scroll(frames: [:], height: 250, first: a, last: c)
        precondition(cursor.selection == b)
        cursor.scroll(frames: [c: row(100)], height: 250, first: a, last: c)
        precondition(cursor.following)
        cursor.scroll(frames: [c: row(-100, 500)], height: 250, first: a, last: c)
        precondition(cursor.selection == c && !cursor.following)
        cursor.study(a)
        cursor.reconcile(in: Array(lines.dropFirst()))
        precondition(cursor.selection == b)
        cursor.reconcile(in: [])
        precondition(cursor.following && cursor.active(in: []) == nil)
        precondition(FeedCursor.filter(lines, query: "about", mode: .learning).map(\.id) == [a])
        precondition(FeedCursor.filter(lines, query: "about", mode: .immersion).isEmpty)
        precondition(FeedCursor.filter(lines, query: "cake", mode: .immersion).isEmpty)
        precondition(FeedCursor.filter(lines, query: "chi dao", mode: .immersion).first?.id == a)
        precondition(FeedCursor.filter(lines, query: "你决定", mode: .immersion).first?.id == b)
        print("Feed focus, previous and next, follow, scrolling, retention and search passed")
    }
}
