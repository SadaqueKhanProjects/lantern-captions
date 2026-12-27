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
    var stops = 0
    func start(onPCM: @escaping (Data) -> Void, onError: @escaping (String) -> Void) async throws {
        interrupt = onError
        send = onPCM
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

    static func line(_ n: Int) -> Caption {
        Caption(english: "Thanks #\(n)", chinese: "谢谢！", pinyin: "Xiè xie!", lagMs: 250)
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
        source.send?(Data())
        precondition(engine.packets == 1)
        session.respond(to: first, keepListening: true)
        precondition(session.phase == .live && session.checkIn == nil && engine.finishCount == 0)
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
        session.toggle()
        try await wait { session.checkIn != nil }
        session.respond(to: second, keepListening: true)
        previousSend?(Data())
        precondition(engine.packets == 0)
        engine.final = line(45)
        try await wait { !session.active }
        precondition(session.stoppedForInactivity && session.checkIn == nil && source.stops == 2)
        precondition(session.current?.english == "Thanks #45" && engine.finishCount == 1)
        session.toggle()
        try await wait { session.checkIn != nil }
        precondition(!session.stoppedForInactivity)
        source.interrupt?("Interrupted")
        try await wait { !session.active }
        precondition(session.checkIn == nil && source.stops == 3)
        print("Hourly deadline, renewal, audio cutoff, interruption and unattended stop passed")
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

        precondition(session.recent.isEmpty && !session.migrationFailed)
        session.toggle()
        try await wait { session.phase == .live }
        for i in 0..<120 { engine.emit(.caption(line(i))) }
        try await wait { session.lines.count == 120 }
        precondition(session.lines.first?.caption.english == "Thanks #0")
        engine.final = line(120)
        session.stop()
        var quitReady = false
        session.stop { quitReady = true }
        try await wait { quitReady }
        precondition(!session.active && engine.finishCount == 1)
        let previous = engine!
        precondition(session.recent.count == 1)
        let first = session.recent[0]
        precondition(session.latestID == first.id && first.lines.count == 121)
        precondition(first.lines.last?.caption.english == "Thanks #120")
        precondition(!FileManager.default.fileExists(atPath: store.directory.path))
        let reopened = Session(store: store)
        precondition(reopened.recent.isEmpty && reopened.current == nil)

        session.toggle()
        try await wait { session.phase == .live }
        previous.emit(.caption(line(999)))
        session.stop()
        try await wait { !session.active }
        precondition(session.lines.isEmpty && session.recent.count == 1)

        session.toggle()
        try await wait { session.phase == .live }
        engine.emit(.caption(line(222)))
        try await wait { !session.lines.isEmpty }
        session.delete(first.id)
        precondition(session.lines.count == 1 && session.recent.isEmpty)
        session.stop()
        try await wait { !session.active }
        let second = session.recent[0].id
        session.toggle()
        try await wait { session.phase == .live }
        engine.final = line(444)
        source.interrupt?("Capture ended")
        try await wait { !session.active }
        precondition(session.issue == "Capture ended" && engine.finishCount == 1)
        precondition(session.recent.count == 2 && session.recent.last?.id == second)
        precondition(session.recent.first?.lines.first?.caption.english == "Thanks #444")
        session.delete(session.recent[0].id)
        precondition(session.current == nil && session.recent.count == 1)
        session.clearHistory()
        precondition(session.recent.isEmpty && session.lines.isEmpty)
        precondition(!FileManager.default.fileExists(atPath: store.directory.path))

        try await checkExpiry(store: store)
        print("In-memory sessions, final caption, quit, deletion, interruptions and rolling expiry passed")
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
        precondition(session.recent.count == 1 && session.lines.count == 1)
        try await wait { session.recent.isEmpty }
        precondition(session.current == nil && session.latestID == nil && session.lines.isEmpty)
        precondition(!FileManager.default.fileExists(atPath: store.directory.path))
    }
}
