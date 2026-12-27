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

    // Keep collection transforms synchronous. On Sonoma under Rosetta,
    // map/filter inside these async test methods can stall the test runner.
    static func identifiers(_ lines: [HistoryLine]) -> [UUID] {
        lines.map(\.id)
    }

    static func sampleFeed() -> (captions: [Caption], ids: [UUID]) {
        let captions = (0..<121).map { line($0) }
        return (captions, captions.map(\.id))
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
        precondition(identifiers(session.lines) == [beforeRenewal.id])
        session.toggle()
        try await wait { session.checkIn != nil }
        precondition(session.lines.isEmpty)
        session.respond(to: second, keepListening: true)
        previousSend?(Data())
        precondition(engine.packets == 0)
        engine.final = line(45)
        try await wait { !session.active }
        precondition(session.stoppedForInactivity && session.checkIn == nil && source.stops == 2)
        precondition(session.current?.english == "Thanks #45" && engine.finishCount == 1)
        precondition(identifiers(session.lines) == [engine.final!.id])
        session.toggle()
        try await wait { session.checkIn != nil }
        precondition(!session.stoppedForInactivity && session.lines.isEmpty)
        source.interrupt?("Interrupted")
        try await wait { !session.active }
        precondition(session.checkIn == nil && source.stops == 3 && session.lines.isEmpty)
        print("Hourly deadline, renewal, audio cutoff, interruption and unattended stop passed")
    }

    static func checkUnsuccessfulStarts(_ session: Session, source: TestSource,
                                        engine: () -> TestEngine) async throws {
        let retained = identifiers(session.lines)
        precondition(!retained.isEmpty)
        session.toggle()
        precondition(session.phase == .loading && identifiers(session.lines) == retained)
        session.stop()
        precondition(!session.active && identifiers(session.lines) == retained)

        source.pauseConnection = true
        session.toggle()
        try await wait { source.pending != nil }
        precondition(session.phase == .requesting && identifiers(session.lines) == retained)
        engine().emit(.caption(line(998)))
        source.interrupt?("Connection failed")
        try await wait { !session.active }
        precondition(session.issue == "Connection failed" && identifiers(session.lines) == retained)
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

        precondition(session.lines.isEmpty && !session.migrationFailed)
        let started = Date()
        session.toggle()
        try await wait { session.phase == .live }
        let (captions, ids) = sampleFeed()
        for caption in captions.dropLast() { engine.emit(.caption(caption)) }
        try await wait { session.lines.count == 120 }
        let liveIDs = identifiers(session.lines)
        precondition(liveIDs == Array(ids.dropLast()))
        precondition(session.lines.first!.timestamp >= started)
        engine.final = captions.last
        session.stop()
        var quitReady = false
        session.stop { quitReady = true }
        try await wait { quitReady }
        precondition(!session.active && engine.finishCount == 1)
        let previous = engine!
        precondition(identifiers(session.lines) == ids && session.current?.id == ids.last)
        precondition(!FileManager.default.fileExists(atPath: store.directory.path))
        let reopened = Session(store: store)
        precondition(reopened.lines.isEmpty && reopened.current == nil)

        session.delete(ids[50])
        session.delete(ids[50])
        var remaining = ids
        remaining.remove(at: 50)
        precondition(identifiers(session.lines) == remaining && session.current?.id == ids.last)
        try await checkUnsuccessfulStarts(session, source: source) { engine }

        session.toggle()
        try await wait { session.phase == .live }
        precondition(session.lines.isEmpty && session.current == nil && session.issue == nil)
        previous.emit(.caption(line(999)))
        previous.emit(.finished)
        let next = line(222, lagMs: 0)
        engine.emit(.caption(next))
        try await wait { session.current?.id == next.id }
        precondition(session.active && identifiers(session.lines) == [next.id])
        session.clearHistory()
        precondition(session.phase == .live && session.lines.isEmpty && session.current == nil)
        try await Task.sleep(for: .milliseconds(200))
        let spoken = line(333, lagMs: 100)
        let earliest = Date().addingTimeInterval(-0.1)
        engine.emit(.caption(spoken))
        try await wait { session.current?.id == spoken.id }
        let timestamp = session.lines[0].timestamp
        precondition(timestamp >= earliest && timestamp <= Date().addingTimeInterval(-0.1))
        engine.final = line(444, lagMs: 5000)
        source.interrupt?("Capture ended")
        try await wait { !session.active }
        precondition(session.issue == "Capture ended" && engine.finishCount == 1)
        precondition(identifiers(session.lines) == [spoken.id, engine.final!.id])
        precondition(session.lines.last!.timestamp == timestamp)
        session.delete(spoken.id)
        precondition(session.lines.count == 1 && session.current?.id == engine.final!.id)
        session.clearHistory()
        precondition(session.lines.isEmpty && session.current == nil)
        precondition(!FileManager.default.fileExists(atPath: store.directory.path))

        try await checkExpiry(store: store)
        try checkLegacyFeed(store: store)
        print("Stopped review, failed and cancelled starts, fresh sessions, timestamps, final caption, deletion and expiry passed")
    }

    static func checkExpiry(store: TranscriptStore) async throws {
        var engine: TestEngine!
        let session = Session(store: store, lifetime: 0.8, makeEngine: { handler in
            engine = TestEngine(handler)
            return engine
        }, makeSource: { TestSource() })
        session.toggle()
        try await wait { session.phase == .live }
        engine.emit(.caption(line(1)))
        try await wait { session.lines.count == 1 }
        try await Task.sleep(for: .milliseconds(400))
        engine.emit(.caption(line(2)))
        try await wait { session.lines.count == 2 }
        try await wait { session.lines.count == 1 }
        precondition(session.active && session.current?.english == "Thanks #2")
        session.stop()
        try await wait { !session.active }
        precondition(session.lines.count == 1)
        try await wait { session.lines.isEmpty }
        precondition(session.current == nil)
        precondition(!FileManager.default.fileExists(atPath: store.directory.path))
    }

    static func checkLegacyFeed(store: TranscriptStore) throws {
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
        precondition(session.lines.map(\.caption.english) == ["One", "Two", "Three", "Four"])
        precondition(session.lines.map(\.timestamp) == [0, 30, 70, 90].map { start.addingTimeInterval($0) })
        precondition(session.lines[0].recorded.duration(to: .now) >= .seconds(120))
        precondition(session.current?.english == "Four")
    }
}
