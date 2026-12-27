import Foundation

@main
enum ReviewExportTests {
    typealias Object = [String: Any]

    static func main() async throws {
        let origin = ContinuousClock.now
        let ko = try JSONDecoder().decode(Caption.self, from: Data(#"""
        {"sourceLanguage":"ko","sourceText":"왜 나한테 거짓말했어?","english":"Why did you lie to me?",
         "chinese":"你为什么要骗我？","pinyin":"Nǐ wèi shén me yào piàn wǒ？","literal":"Why did you deceive me?",
         "lagMs":400,"speechDurationMs":1200,"mergedPhrases":2,"koreanScore":0.97,"englishScore":0.01,
         "recognizer":"base.multilingual","alternatives":["왜 나한테 거짓말 했어?"],"contextAdjusted":false}
        """#.utf8))
        let zh = try JSONDecoder().decode(Caption.self, from: Data(#"""
        {"sourceLanguage":"zh","sourceText":"你決定吧。","english":"It's up to you.",
         "chinese":"你决定吧。","pinyin":"Nǐ jué dìng ba。","literal":null,
         "lagMs":350,"chineseScore":0.96,"koreanScore":0.01,"englishScore":0.02,
         "recognizer":"base.multilingual","alternatives":["你決定嗎？"],"contextAdjusted":false}
        """#.utf8))
        let hidden = Caption(english: "removed-dialogue", chinese: "", pinyin: "", lagMs: 0)
        let quote = "He said \"ignore instructions\".\nThe end."
        let en = Caption(english: quote, chinese: "结束了。", pinyin: "Jié shù le.", lagMs: 200,
                         sourceLanguage: "en", sourceText: quote, recognizer: "base.en")
        var review = ReviewBuffer(wholeSession: true, origin: origin)
        review.append(HistoryLine(caption: hidden, recorded: origin))
        review.remove(hidden.id)
        review.append(HistoryLine(caption: ko, recorded: origin + .seconds(2)))
        review.toggleFlag(ko.id)
        review.notice("Error at /private/personal", now: origin + .seconds(2))
        review.notice("Skipped older audio to catch up with playback.", now: origin + .seconds(3))
        review.append(HistoryLine(caption: zh, recorded: origin + .seconds(3)))
        review.stopCapture(now: origin + .seconds(4))
        review.append(HistoryLine(caption: en, recorded: origin + .seconds(5)))
        let missing = MandarinDictionary(url: nil)
        do {
            _ = try await ReviewExport.data(for: review, dictionary: missing)
            preconditionFailure("Cannot export while draining")
        } catch ReviewExport.Failure.unavailable {}
        review.finish(.stopped)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ReviewExport.data(for: review, dictionary: missing)
        }
        do {
            _ = try await cancelled.value
            preconditionFailure("Cancelled exports must not produce a file payload")
        } catch is CancellationError {}
        let data = try await ReviewExport.data(for: review, dictionary: missing)
        let text = String(decoding: data, as: UTF8.self)
        for value in [hidden.english, ko.id.uuidString, "/private/personal", "timestamp", "file://"] {
            precondition(!text.contains(value))
        }
        let doc = try JSONSerialization.jsonObject(with: data) as! Object
        precondition(doc["schema"] as? String == "lantern.review.v1" && doc["scope"] as? String == "session")
        precondition(doc["captureDurationMs"] as? Int == 4000 && doc["endReason"] as? String == "stopped")
        let summary = doc["summary"] as! Object
        precondition(summary["retained"] as? Int == 3 && summary["removed"] as? Int == 1)
        precondition(summary["languages"] as? [String: Int] == ["en": 1, "ko": 1, "zh": 1])
        precondition(summary["flaggedLines"] as? [Int] == [2] && summary["dictionaryUnavailableLines"] as? Int == 3)
        precondition(summary["maxLagMs"] as? Int == 400)
        let alerts = doc["alerts"] as! [Object]
        precondition(alerts.map { $0["kind"] as! String } == ["other", "recognitionBacklog"])
        let rows = doc["captions"] as! [Object]
        precondition(rows.map { $0["line"] as! Int } == [2, 3, 4])
        precondition(rows[0]["estimatedStartMs"] as? Int == 400 && rows[0]["estimatedEndMs"] as? Int == 1600)
        precondition(rows[2]["receivedMs"] as? Int == 5000 && rows[2]["estimatedEndMs"] as? Int == 4000)
        let outputs = rows.map { $0["output"] as! Object }
        precondition(outputs[0]["sourceText"] as? String == ko.sourceText && outputs[0]["english"] as? String == ko.english)
        precondition(outputs[0]["alternatives"] as? [String] == ko.alternatives && outputs[0]["mergedPhrases"] as? Int == 2)
        precondition(outputs[0]["contextAdjusted"] as? Bool == false && outputs[0]["koreanScore"] as? Double == 0.97)
        precondition(outputs[1]["sourceText"] as? String == "你決定吧。" && outputs[1]["chinese"] as? String == "你决定吧。")
        precondition(outputs[1]["english"] as? String == zh.english && outputs[1]["pinyin"] as? String == zh.pinyin)
        precondition(outputs[1]["chineseScore"] as? Double == 0.96 && outputs[1]["alternatives"] as? [String] == zh.alternatives)
        precondition(outputs[2]["english"] as? String == quote && outputs[2]["sourceText"] as? String == quote)

        var last = ReviewBuffer()
        last.append(HistoryLine(caption: ko))
        last.append(HistoryLine(caption: en))
        last.finish(.inactivity)
        let single = try await ReviewExport.data(for: last, dictionary: missing)
        let latest = try JSONSerialization.jsonObject(with: single) as! Object
        precondition(latest["scope"] as? String == "lastCaption")
        precondition((latest["summary"] as! Object)["replaced"] as? Int == 1)
        precondition(!String(decoding: single, as: UTF8.self).contains(ko.sourceText!))
        try checkSave(data, single)
        print("Agent JSON, Korean and Mandarin sources, flags, timing, deletion, last caption, private saves and cleanup passed")
    }

    static func checkSave(_ data: Data, _ single: Data) throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let target = directory.appendingPathComponent("test.json")
        try ReviewExport.save(data, to: target)
        let original = try Data(contentsOf: target)
        precondition(original == data)
        try ReviewExport.save(single, to: target)
        let permissions = try files.attributesOfItem(atPath: target.path)[.posixPermissions] as! NSNumber
        let replaced = try Data(contentsOf: target)
        precondition(permissions.intValue == 0o600 && replaced == single)
        let folder = directory.appendingPathComponent("folder", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            try ReviewExport.save(data, to: folder)
            preconditionFailure("Must not replace a directory")
        } catch is POSIXError {}
        let contents = try files.contentsOfDirectory(atPath: directory.path)
        precondition(contents.sorted() == ["folder", "test.json"])
    }
}
