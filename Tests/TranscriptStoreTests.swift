import Foundation

@main
enum TranscriptStoreTests {
    static func expectFailure(_ operation: () throws -> Void) {
        do {
            try operation()
            preconditionFailure("Expected this operation to fail")
        } catch { }
    }

    static func checkLiteralExplanations(in folder: URL) throws {
        let store = TranscriptStore(directory: folder)
        let json = #"{"type":"caption","english":"I'm running late.","chinese":"我要迟到了。","pinyin":"Wǒ yào chí dào le.","lagMs":32"#
        func decode(_ suffix: String) throws -> Caption {
            let event = try JSONDecoder().decode(WorkerEvent.self, from: Data((json + suffix + "}").utf8))
            guard case .caption(let caption) = event else { preconditionFailure("Expected caption") }
            return caption
        }
        let old = try decode("")
        let absent = try decode(#","literal":null"#)
        let explained = try decode(#","literal":"I'm about to be late.""#)
        precondition(old.literal == nil && absent.literal == nil && explained.literal == "I'm about to be late.")
        let multiline = Caption(english: "Literal: a quote.", chinese: "引文", pinyin: "Yǐn wén", lagMs: 0,
                                literal: "Quoted\n[00:00:00]\u{2028}文字")
        let lines = [old, explained, absent, multiline].enumerated().map {
            HistoryLine(offset: $0.offset, caption: $0.element)
        }
        let saved = try store.save(id: UUID(), started: Date(), lines: lines)!
        let raw = try String(contentsOf: saved.url, encoding: .utf8)
        precondition(raw.contains("I'm running late.\nLiteral: I'm about to be late.\n\n[00:00:02]"))
        let restored = try store.read(saved)
        precondition(restored.map(\.caption.literal) == [nil, explained.literal, nil, "Quoted [00:00:00] 文字"])
        precondition(restored[3].caption.english == "Literal: a quote.")
        precondition(restored.filter { $0.matches("ABOUT TO") }.map(\.offset) == [1])
        try store.delete(saved)
        let empty = try store.list()
        precondition(empty.isEmpty)

        let prefix = "Lantern captions\n\n[00:00:00]\nNǐ hǎo!\n你好！\nHello!\n"
        for extra in ["Unexpected\n\n", "Literal:  \n\n", "Literal: One\nLiteral: Two\n\n", "Literal: No separator\n"] {
            try (prefix + extra).write(to: saved.url, atomically: true, encoding: .utf8)
            let items = try store.list()
            precondition(items.count == 1)
            expectFailure { _ = try store.read(items[0]) }
        }
    }

    static func main() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: root) }
        try checkLiteralExplanations(in: root.appendingPathComponent("Explanations"))
        let folder = root.appendingPathComponent("Saved sessions", isDirectory: true)
        let store = TranscriptStore(directory: folder)
        let other = TranscriptStore(directory: root.appendingPathComponent("Other"))
        let started = Date(timeIntervalSince1970: 1_800_001_000.123)
        let id = UUID()
        let initial = try store.list()
        let empty = try store.save(id: id, started: started, lines: [])
        precondition(initial.isEmpty && empty == nil && !manager.fileExists(atPath: folder.path))

        let lines = (0..<1200).map { n in
            HistoryLine(offset: n * 367, caption: Caption(english: "Where are we going today? #\(n)",
                chinese: "我们今天去哪儿？", pinyin: "Wǒ men jīn tiān qù nǎr?", lagMs: 12345678))
        }
        let saved = try store.save(id: id, started: started, lines: lines)!
        print("Transcript bytes for 1,200 captions:", saved.bytes)
        let raw = try String(contentsOf: saved.url, encoding: .utf8)
        precondition(saved.bytes == raw.utf8.count)
        precondition(raw.contains("[00:00:00]\nWǒ men jīn tiān qù nǎr?\n我们今天去哪儿？\nWhere are we going today? #0"))
        precondition(!raw.contains("12345678") && !raw.contains(id.uuidString))
        let perms = try manager.attributesOfItem(atPath: saved.url.path)[.posixPermissions] as? NSNumber
        precondition(perms?.intValue == 0o600)
        let restored = try store.read(saved)
        precondition(restored.count == 1200 && restored[1000].timecode == "101:56:40")
        precondition(restored[0].matches("WO men") && restored[0].matches("jīn tiān"))
        precondition(restored[0].matches("哪儿") && restored[0].matches("TODAY"))
        precondition(!restored[0].matches("tomorrow"))
        for (line, original) in zip(restored, lines) {
            precondition(line.offset == original.offset && line.caption.pinyin == original.caption.pinyin)
            precondition(line.caption.chinese == original.caption.chinese && line.caption.english == original.caption.english)
        }

        let second = try store.save(id: UUID(), started: started, lines: [lines[0]])!
        let newer = try store.save(id: UUID(), started: started.addingTimeInterval(1), lines: [lines[1]])!
        let listed = try store.list()
        precondition(listed.first == newer && listed.contains(saved) && listed.contains(second) && listed.count == 3)
        expectFailure { _ = try store.save(id: id, started: started, lines: [lines[0]]) }
        let unchanged = try store.read(saved)
        precondition(unchanged.count == 1200)
        let copy = try other.save(id: id, started: started, lines: lines)!
        expectFailure { _ = try other.read(saved) }
        expectFailure { try other.delete(saved) }
        try store.delete(saved)
        expectFailure { _ = try store.read(saved) }
        expectFailure { try store.delete(saved) }
        let otherList = try other.list()
        precondition(otherList == [copy])

        try manager.createSymbolicLink(at: saved.url, withDestinationURL: copy.url)
        expectFailure { _ = try store.read(saved) }
        expectFailure { try store.delete(saved) }
        expectFailure { _ = try store.save(id: id, started: started, lines: lines) }
        let link = root.appendingPathComponent("Link")
        try manager.createSymbolicLink(at: link, withDestinationURL: folder)
        expectFailure { _ = try TranscriptStore(directory: link).list() }
        expectFailure { _ = try TranscriptStore(directory: link).save(id: UUID(), started: started, lines: lines) }

        let oldText = try String(contentsOf: second.url, encoding: .utf8)
        precondition(oldText == "Lantern captions\n\n[00:00:00]\nWǒ men jīn tiān qù nǎr?\n我们今天去哪儿？\nWhere are we going today? #0\n\n")
        let replacement = oldText.replacingOccurrences(of: "#0", with: "#1")
        try replacement.write(to: second.url, atomically: true, encoding: .utf8)
        expectFailure { _ = try store.read(second) }
        expectFailure { try store.delete(second) }
        precondition(manager.fileExists(atPath: second.url.path))

        let note = "Unrelated data"
        try note.write(to: second.url, atomically: true, encoding: .utf8)
        try note.write(to: folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        expectFailure { try store.delete(second) }
        expectFailure { _ = try store.save(id: second.id, started: started, lines: lines) }
        let noteText = try String(contentsOf: second.url, encoding: .utf8)
        precondition(noteText == note)
        let filtered = try store.list()
        precondition(filtered == [newer])
        let invalidStore = TranscriptStore(directory: second.url)
        expectFailure { _ = try invalidStore.list() }
        expectFailure { _ = try invalidStore.save(id: id, started: started, lines: lines) }
        for malformed in ["incomplete", "[00:61:00]", "[9223372036854775807:00:00]", "[00:00:00]\nExtra"] {
            let bad = "Lantern captions\n\n\(malformed)\nNǐ hǎo!\n你好！\nHello!\n\n"
            try bad.write(to: newer.url, atomically: true, encoding: .utf8)
            let edited = try store.list()
            precondition(edited.count == 1)
            expectFailure { _ = try store.read(edited[0]) }
        }
        let contents = try manager.contentsOfDirectory(atPath: folder.path)
        precondition(!contents.contains { $0.hasSuffix(".tmp") })
        print("Transcript store passed 1,200-line round trip, optional explanations, search, permissions, ordering, collisions, isolation, deletion, invalid files and symlinks")
    }
}
