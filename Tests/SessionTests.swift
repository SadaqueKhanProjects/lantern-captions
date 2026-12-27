import Foundation

final class TestEngine: SpeechEngine {
    let emit: (WorkerEvent) -> Void
    var final: Caption?
    var finishCount = 0
    init(_ emit: @escaping (WorkerEvent) -> Void) { self.emit = emit }
    func start(resources: URL) throws { emit(.ready) }
    func send(_ audio: Data) {}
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
    func start(onPCM: @escaping (Data) -> Void, onError: @escaping (String) -> Void) async throws {
        interrupt = onError
    }
    func stop() async {}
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

    static func main() async throws {
        let name = "LanternTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        let store = TranscriptStore(directory: root.appendingPathComponent("Sessions"))
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        var engine: TestEngine!
        let source = TestSource()
        let session = Session(store: store, defaults: defaults, makeEngine: { handler in
            engine = TestEngine(handler)
            return engine
        }, makeSource: { source })

        precondition(session.autosave && session.saved.isEmpty)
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
        let reopened = Session(store: store, defaults: defaults)
        precondition(reopened.saved.count == 1)
        let file = reopened.saved[0]
        let restored = try reopened.read(file)
        precondition(restored.count == 121 && restored.last?.caption.english == "Thanks #120")

        session.toggle()
        try await wait { session.phase == .live }
        previous.emit(.caption(line(999)))
        session.stop()
        try await wait { !session.active }
        precondition(session.lines.isEmpty && session.saved == [file])

        session.autosave = false
        session.toggle()
        try await wait { session.phase == .live }
        engine.emit(.caption(line(222)))
        try await wait { !session.lines.isEmpty }
        try session.delete(file)
        precondition(session.lines.count == 1 && session.saved.isEmpty)
        session.stop()
        try await wait { !session.active }
        let privateSession = Session(store: store, defaults: defaults)
        precondition(!privateSession.autosave && privateSession.saved.isEmpty)

        // Simulate a save failure without changing permissions or filling the disk.
        session.autosave = true
        try FileManager.default.removeItem(at: store.directory)
        try Data().write(to: store.directory)
        session.toggle()
        try await wait { session.phase == .live }
        engine.emit(.caption(line(333)))
        engine.emit(.error("Test interruption"))
        try await wait { session.saveFailed }
        session.toggle()
        precondition(!session.active && session.lines.count == 1)
        try FileManager.default.removeItem(at: store.directory)
        session.retrySave()
        precondition(!session.saveFailed && session.saved.count == 1)
        try session.delete(session.saved[0])
        precondition(session.saved.isEmpty && session.current == nil)
        session.toggle()
        try await wait { session.phase == .live }
        engine.final = line(444)
        source.interrupt?("Capture ended")
        try await wait { !session.active }
        precondition(session.issue == "Capture ended" && engine.finishCount == 1)
        let interrupted = try session.read(session.saved[0])
        precondition(interrupted.count == 1 && interrupted.first?.caption.english == "Thanks #444")
        print("Session boundaries, final caption, quit, private mode, deletion and save retry passed")
    }
}
