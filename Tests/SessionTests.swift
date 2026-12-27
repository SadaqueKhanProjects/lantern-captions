import Foundation

final class TestEngine: SpeechEngine {
    let emit: (WorkerEvent) -> Void
    var final: Caption?
    var finishCount = 0
    var packets = 0
    init(_ emit: @escaping (WorkerEvent) -> Void) { self.emit = emit }
    func start(resources: URL) throws { emit(.ready) }
    func send(_ audio: Data) { packets += 1 }
    func stop() {}
    func finish() {
        finishCount += 1
        if let final { emit(.caption(final)) }
        emit(.finished)
    }
}

@MainActor
final class TestSource: PlaybackSource {
    var interrupt: ((String) -> Void)?
    var send: ((Data) -> Void)?
    var pauseConnection = false
    var pending: CheckedContinuation<Void, Never>?
    var stops = 0
    func start(onPCM: @escaping (Data) -> Void, onError: @escaping (String) -> Void) async throws {
        interrupt = onError
        send = onPCM
        if pauseConnection { await withCheckedContinuation { pending = $0 } }
    }
    func stop() async { stops += 1 }
}

@main @MainActor
enum SessionTests {
    static func wait(for predicate: () -> Bool) async throws {
        for _ in 0..<200 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        preconditionFailure("Timed out waiting for session state")
    }

    static func line(_ n: Int, lagMs: Int = 250) -> Caption {
        Caption(english: "Thanks #\(n)", chinese: "谢谢！", pinyin: "Xiè xie!", lagMs: lagMs)
    }

    static func checkDeadlines() {
        let gate = ListeningLimit()
        let start = ContinuousClock.now
        precondition(!gate.forward(now: start) { preconditionFailure() })
        let first = gate.schedule(.init(), now: start)!
        precondition(first.prompt == start + .seconds(3600))
        precondition(first.deadline == start + .seconds(3660))
        precondition(gate.schedule(.init(), replacing: first, now: start) == nil)
        precondition(gate.forward(now: first.deadline - .milliseconds(1)) {})
        let next = gate.schedule(.init(), replacing: first, now: first.prompt + .seconds(30))!
        precondition(next.prompt == start + .seconds(7230))
        precondition(gate.schedule(.init(), replacing: first, now: first.prompt) == nil)
        precondition(gate.forward(now: first.deadline) {})
        // A late answer is invalid even if the main actor has yet to run the timer.
        precondition(gate.schedule(.init(), replacing: next, now: next.deadline) == nil)
        precondition(!gate.forward(now: next.deadline) { preconditionFailure() })
        precondition(!gate.forward(now: next.deadline + .seconds(5000)) { preconditionFailure() })
        gate.close()
        precondition(!gate.forward(now: start) { preconditionFailure() })
    }

    static func checkInFlow(store: TranscriptStore) async throws {
        var engine: TestEngine!
        let source = TestSource()
        let session = Session(store: store,
                              timing: .init(interval: .milliseconds(100), responseTime: .milliseconds(600)),
                              makeEngine: { handler in
                                  engine = TestEngine(handler)
                                  return engine
                              }, makeSource: { source })
        session.toggle()
        try await wait { session.checkIn != nil }
        let first = session.checkIn!
        let beforeRenewal = line(44)
        engine.emit(.caption(beforeRenewal))
        try await wait { session.current?.id == beforeRenewal.id }
        source.send?(Data())
        precondition(engine.packets == 1)
        session.respond(to: first, keepListening: true)
        precondition(session.phase == .live && session.checkIn == nil && engine.finishCount == 0)
        precondition(session.current?.id == beforeRenewal.id)
        try await wait { session.checkIn != nil }
        let second = session.checkIn!
        session.respond(to: first, keepListening: false)
        precondition(first != second && session.phase == .live)
        session.respond(to: second, keepListening: false)
        let previousSend = source.send
        previousSend?(Data())
        precondition(session.checkIn == nil && engine.packets == 1)
        try await wait { !session.active }
        precondition(!session.stoppedForInactivity && source.stops == 1 && engine.finishCount == 1)
        precondition(session.line?.id == beforeRenewal.id)
        session.toggle()
        try await wait { session.checkIn != nil }
        precondition(session.line == nil)
        session.respond(to: second, keepListening: true)
        previousSend?(Data())
        precondition(engine.packets == 0)
        engine.final = line(45)
        try await wait { !session.active }
        precondition(session.stoppedForInactivity && session.checkIn == nil && source.stops == 2)
        precondition(session.current?.english == "Thanks #45" && engine.finishCount == 1)
        precondition(session.line?.id == engine.final!.id)
        precondition(session.reviewSnapshot()?.end == .inactivity)
        session.toggle()
        try await wait { session.checkIn != nil }
        precondition(!session.stoppedForInactivity && session.line == nil)
        source.interrupt?("Interrupted")
        try await wait { !session.active }
        precondition(session.checkIn == nil && source.stops == 3 && session.line == nil)
        precondition(session.reviewSnapshot() == nil)
        print("Hourly deadline, renewal, audio cutoff, interruption and unattended stop passed")
    }

    static func checkUnsuccessfulStarts(_ session: Session, source: TestSource,
                                        engine: () -> TestEngine) async throws {
        let retained = session.line?.id
        let ids = session.reviewSnapshot()!.entries.map { $0.line.id }
        precondition(retained != nil)
        session.toggle()
        precondition(session.phase == .loading && session.line?.id == retained)
        session.stop()
        precondition(!session.active && session.line?.id == retained)
        precondition(session.reviewSnapshot()?.entries.map { $0.line.id } == ids)

        source.pauseConnection = true
        session.toggle()
        try await wait { source.pending != nil }
        precondition(session.phase == .requesting && session.line?.id == retained)
        engine().emit(.caption(line(998)))
        source.interrupt?("Connection failed")
        try await wait { !session.active }
        precondition(session.issue == "Connection failed" && session.line?.id == retained)
        precondition(session.reviewSnapshot()?.entries.map { $0.line.id } == ids)
        source.pauseConnection = false
        source.pending?.resume()
        source.pending = nil
    }

    static func main() async throws {
        let name = "LanternTests-" + UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        let store = TranscriptStore(directory: root.appendingPathComponent("Sessions"))
        defer {
            try? FileManager.default.removeItem(at: root)
        }
        checkDeadlines()
        try await checkInFlow(store: store)
        var engine: TestEngine!
        let source = TestSource()
        let session = Session(store: store, makeEngine: { handler in
            engine = TestEngine(handler)
            return engine
        }, makeSource: { source })

        precondition(session.line == nil && !session.migrationFailed)
        precondition(!session.keepTranscript && session.reviewSnapshot() == nil)
        let started = Date()
        session.toggle()
        try await wait { session.phase == .live }
        let firstSource = source.send
        let audible = Data([0xff, 0x01])
        firstSource?(audible)
        try await wait { session.hasSound }
        // A subsequent sample extends the indicator even while it is lit.
        try await Task.sleep(for: .milliseconds(350))
        let refreshed = ContinuousClock.now
        firstSource?(audible)
        try await wait { !session.hasSound }
        precondition(ContinuousClock.now >= refreshed + .seconds(1))
        firstSource?(audible)
        try await wait { session.hasSound }
        let initial = line(0)
        engine.emit(.caption(initial))
        try await wait { session.line?.id == initial.id }
        precondition(session.line!.timestamp >= started)
        session.clearHistory()
        precondition(session.phase == .live && session.line == nil && session.current == nil)
        precondition(session.review.entries.isEmpty)
        for n in 1..<120 { engine.emit(.caption(line(n))) }
        try await wait { session.current?.english == "Thanks #119" }
        session.delete(initial.id)
        precondition(session.current?.english == "Thanks #119")
        precondition(!session.review.wholeSession && session.review.entries.count == 1)
        precondition(session.reviewSnapshot() == nil)
        engine.final = line(120)
        session.stop()
        precondition(session.reviewSnapshot() == nil)
        var quitReady = false
        session.stop { quitReady = true }
        try await wait { quitReady }
        precondition(!session.active && engine.finishCount == 1)
        precondition(!session.hasSound)
        let previous = engine!
        precondition(session.line?.id == previous.final?.id && session.current?.english == "Thanks #120")
        precondition(session.reviewSnapshot()?.entries.map { $0.line.id } == [previous.final!.id])
        precondition(!FileManager.default.fileExists(atPath: store.directory.path))
        let reopened = Session(store: store)
        precondition(reopened.line == nil && reopened.current == nil)

        session.keepTranscript = true
        try await checkUnsuccessfulStarts(session, source: source) { engine }
        precondition(session.keepTranscript)
        session.toggle()
        try await wait { session.phase == .live }
        precondition(session.line == nil && session.current == nil && session.issue == nil)
        precondition(!session.keepTranscript && session.review.wholeSession && session.review.entries.isEmpty)
        firstSource?(audible)
        previous.emit(.caption(line(999)))
        previous.emit(.warning("Stale warning"))
        previous.emit(.finished)
        let next = line(222, lagMs: 0)
        engine.emit(.caption(next))
        try await wait { session.current?.id == next.id }
        precondition(session.active && session.line?.id == next.id && !session.hasSound)
        precondition(session.review.entries.map { $0.line.id } == [next.id] && session.review.alerts.isEmpty)
        session.delete(next.id)
        precondition(session.phase == .live && session.line == nil && session.current == nil)
        precondition(session.review.wholeSession && session.review.entries.isEmpty)
        try await Task.sleep(for: .milliseconds(200))
        let spoken = line(333, lagMs: 100)
        let earliest = Date().addingTimeInterval(-0.1)
        engine.emit(.caption(spoken))
        try await wait { session.current?.id == spoken.id }
        let timestamp = session.line!.timestamp
        precondition(timestamp >= earliest && timestamp <= Date().addingTimeInterval(-0.1))
        session.toggleFlag(spoken.id)
        for _ in 0..<2 { engine.emit(.warning("Skipped older audio to catch up with playback.")) }
        engine.final = line(444, lagMs: 5000)
        source.interrupt?("Capture ended")
        try await wait { !session.active }
        precondition(session.issue == "Capture ended" && engine.finishCount == 1)
        precondition(session.line?.id == engine.final!.id)
        precondition(session.line!.timestamp == timestamp)
        session.toggleFlag(spoken.id)
        session.delete(spoken.id)
        precondition(session.current?.id == engine.final!.id)
        let review = session.reviewSnapshot()!
        precondition(review.wholeSession && review.end == .interrupted)
        precondition(review.entries.map { $0.line.id } == [spoken.id, engine.final!.id])
        precondition(review.entries.map(\.flagged) == [true, false])
        precondition(review.alerts.map(\.count) == [2])
        precondition(!FileManager.default.fileExists(atPath: store.directory.path))
        let exported = root.appendingPathComponent("review.json")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        session.toggleFlag(engine.final!.id)
        try await session.exportReview(to: exported)
        let bytes = try Data(contentsOf: exported)
        let json = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        let summary = json["summary"] as! [String: Any]
        precondition(summary["flaggedLines"] as? [Int] == [2, 3] && !session.exporting)
        try await checkUnsuccessfulStarts(session, source: source) { engine }
        session.delete(review.entries.last!.line.id)
        precondition(session.line == nil && session.current == nil)
        precondition(session.reviewSnapshot()?.entries.map { $0.line.id } == [spoken.id])
        session.clearHistory()
        precondition(session.reviewSnapshot() == nil && session.review.alerts.isEmpty)
        do {
            try await session.exportReview(to: exported)
            preconditionFailure("Cannot export cleared text")
        } catch ReviewExport.Failure.unavailable {}
        let remaining = try Data(contentsOf: exported)
        precondition(remaining == bytes)
        precondition(!FileManager.default.fileExists(atPath: store.directory.path))

        try await checkExpiry(store: store)
        try checkLegacyCaption(store: store)
        print("Latest-only retention, opt-in review, flags, warnings, restarts, timestamps, final caption, deletion and expiry passed")
    }

    static func checkExpiry(store: TranscriptStore) async throws {
        var engine: TestEngine!
        let session = Session(store: store, lifetime: 0.8, makeEngine: { handler in
            engine = TestEngine(handler)
            return engine
        }, makeSource: { TestSource() })
        session.keepTranscript = true
        session.toggle()
        try await wait { session.phase == .live }
        engine.emit(.caption(line(1)))
        try await wait { session.current?.english == "Thanks #1" }
        try await Task.sleep(for: .milliseconds(400))
        engine.emit(.caption(line(2)))
        try await wait { session.current?.english == "Thanks #2" }
        precondition(session.review.entries.count == 2 && session.reviewSnapshot() == nil)
        // Expire the earlier review entry independently of the visible caption.
        try await wait { session.review.entries.count == 1 }
        precondition(session.active && session.current?.english == "Thanks #2")
        session.stop()
        try await wait { !session.active }
        precondition(session.reviewSnapshot()?.entries.map(\.number) == [2])
        precondition(session.current?.english == "Thanks #2")
        try await wait { session.line == nil }
        precondition(session.current == nil && session.reviewSnapshot() == nil)
        precondition(!FileManager.default.fileExists(atPath: store.directory.path))
    }

    static func checkLegacyCaption(store: TranscriptStore) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let start = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970) - 120)
        func fixture(after seconds: TimeInterval, body: String) throws {
            let stamp = store.stamp.string(from: start.addingTimeInterval(seconds))
            let file = store.directory.appendingPathComponent("\(stamp)_\(UUID().uuidString).txt")
            try Data("Lantern captions\n\n\(body)".utf8).write(to: file)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        try fixture(after: 0, body: "[00:00:00]\nYī\n一\nOne\n\n[00:01:10]\nSān\n三\nThree\n\n")
        try fixture(after: 30, body: "[00:00:00]\nÈr\n二\nTwo\n\n[00:01:00]\nSì\n四\nFour\n\n")
        try fixture(after: 50, body: "Broken")
        let session = Session(store: store)
        precondition(session.migrationFailed)
        precondition(session.line?.timestamp == start.addingTimeInterval(90))
        precondition(session.line!.recorded.duration(to: .now) >= .seconds(30))
        precondition(session.current?.english == "Four")
        precondition(session.reviewSnapshot() == nil)
        session.clearHistory()
        precondition(session.current == nil)
        precondition(Session(store: store).current == nil)
    }
}
