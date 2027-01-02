import Foundation
import ScreenCaptureKit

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
    var interrupt: ((Error) -> Void)?
    var startupError: Error?
    var send: ((Data) -> Void)?
    var pauseConnection = false
    var pending: CheckedContinuation<Void, Never>?
    var stops = 0
    func start(onPCM: @escaping (Data) -> Void, onError: @escaping (Error) -> Void) async throws {
        if let startupError { throw startupError }
        interrupt = onError
        send = onPCM
        if pauseConnection { await withCheckedContinuation { pending = $0 } }
    }
    func stop() async { stops += 1 }
}

@main @MainActor
enum SessionTests {
    static func testError(_ message: String) -> NSError {
        NSError(domain: "TestAudio", code: 42, userInfo: [NSLocalizedDescriptionKey: message])
    }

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

    static func checkSilentSession(store: TranscriptStore) async throws {
        var engine: TestEngine!
        let source = TestSource()
        let session = Session(store: store,
            timing: .init(responseTime: .milliseconds(500), waitingAfter: .milliseconds(120),
                          standbyAfter: .milliseconds(280), idleAfter: .milliseconds(460)),
            makeEngine: { handler in
                engine = TestEngine(handler)
                return engine
            }, makeSource: { source })
        session.keepTranscript = true
        session.toggle()
        try await wait { session.phase == .live }
        let first = line(1)
        engine.emit(.caption(first))
        try await wait { session.inactivity == .waiting }
        session.holdCaption(first.id)
        try await wait { session.inactivity == .standby }
        source.send?(Data(repeating: 0, count: 320))
        precondition(engine.packets == 0)
        source.send?(Data(repeating: 1, count: 6400))
        try await wait { session.checkIn != nil }
        let silent = session.checkIn!
        precondition(silent.reason == .silence && engine.packets == 1)
        source.send?(Data(repeating: 1, count: 32000))
        try await wait { session.checkIn == nil && session.inactivity == .listening }
        precondition(session.active && engine.packets == 2 && engine.finishCount == 0)
        session.respond(to: silent, keepListening: false)
        engine.emit(.caption(line(2)))
        try await wait { session.newerCount == 1 }
        precondition(session.current?.id == first.id)
        try await wait { session.checkIn != nil }
        session.respond(to: session.checkIn!, keepListening: true)
        precondition(session.checkIn == nil && session.inactivity == .listening)
        // No further callbacks. The timer alone must stop and drain the worker.
        engine.final = line(3)
        try await wait { !session.active }
        precondition(session.stoppedForInactivity && session.checkIn == nil)
        precondition(session.inactivity == .listening && engine.finishCount == 1 && source.stops == 1)
        precondition(session.reviewSnapshot()?.end == .inactivity && session.captionCount == 3)
        precondition(session.current?.id == first.id)
        session.toggle()
        try await wait { session.phase == .live }
        precondition(!session.stoppedForInactivity && session.inactivity == .listening)
        session.stop()
        try await wait { !session.active }
        print("Silent session, automatic wake, held captions, unattended drain and restart passed")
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
        source.interrupt?(testError("Interrupted"))
        try await wait { !session.active }
        precondition(session.checkIn == nil && source.stops == 3 && session.line == nil)
        precondition(session.reviewSnapshot() == nil)
        print("Hourly deadline, renewal, audio cutoff, interruption and unattended stop passed")
    }

    static func checkUnsuccessfulStarts(_ session: Session, source: TestSource,
                                        engine: () -> TestEngine) async throws {
        let retained = session.line?.id
        let keepTranscript = session.keepTranscript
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
        source.interrupt?(testError("Connection failed"))
        try await wait { !session.active }
        precondition(session.issue == "Connection failed (TestAudio 42)" && session.line?.id == retained)
        precondition(session.reviewSnapshot()?.entries.map { $0.line.id } == ids)
        source.pauseConnection = false
        source.pending?.resume()
        source.pending = nil

        let denied = SCStreamError.Code.userDeclined.rawValue
        let audioFailure = SCStreamError.Code.failedToStartAudioCapture.rawValue
        for (domain, code, permission) in [
            (SCStreamError.errorDomain, denied, true),
            ("OtherDomain", denied, false),
            (SCStreamError.errorDomain, audioFailure, false),
            (SCStreamError.errorDomain, denied, true)
        ] {
            source.startupError = NSError(domain: domain, code: code)
            session.toggle()
            try await wait { !session.active }
            precondition(session.needsAccess == permission)
            if !permission { precondition(session.issue?.contains("\(domain) \(code)") == true) }
            precondition(session.line?.id == retained && session.keepTranscript == keepTranscript)
            precondition(session.reviewSnapshot()?.entries.map { $0.line.id } == ids)
        }
        source.startupError = nil
    }

    static func checkConnectionTimeout(store: TranscriptStore) async throws {
        let stalled = TestSource()
        stalled.pauseConnection = true
        let fresh = TestSource()
        var next = stalled
        let session = Session(store: store, connectionTimeout: .milliseconds(150),
                              makeEngine: TestEngine.init, makeSource: { next })
        session.toggle()
        try await wait { stalled.pending != nil && !session.active }
        precondition(!session.needsAccess && session.issue?.contains("in time") == true)
        next = fresh
        session.toggle()
        try await wait { session.phase == .live }
        stalled.pending?.resume()
        stalled.interrupt?(testError("Stale callback"))
        try await Task.sleep(for: .milliseconds(240))
        precondition(session.phase == .live && session.issue == nil && fresh.stops == 0)
        session.stop()
        try await wait { !session.active }
        print("Mac audio timeout and retry passed")
    }

    static func checkLiveRewind(store: TranscriptStore) async throws {
        var engine: TestEngine!
        let source = TestSource()
        let session = Session(store: store, makeEngine: { handler in
            engine = TestEngine(handler)
            return engine
        }, makeSource: { source })
        session.toggle()
        try await wait { session.phase == .live }
        session.previousCaption()
        session.nextCaption()
        precondition(session.followingLive && session.captionCount == 0 && session.captionPosition == 0)
        precondition(!session.showsCaptionNavigation)

        // A word click can pause display before the next caption exists.
        // Identical phrases still represent two different choices.
        let one = line(1), repeated = line(1), three = line(3)
        engine.emit(.caption(one))
        try await wait { session.current?.id == one.id }
        precondition(session.showsCaptionNavigation)
        session.holdCaption(repeated.id)
        precondition(session.followingLive)
        session.holdCaption(one.id)
        precondition(!session.followingLive && !session.canGoBack && !session.canGoForward)
        session.backToLive()
        precondition(session.followingLive)
        session.holdCaption(one.id)
        source.send?(Data())
        engine.emit(.caption(repeated))
        engine.emit(.caption(three))
        try await wait { session.newerCount == 2 }
        precondition(engine.packets == 1 && session.current?.id == one.id && session.captionPosition == 1)
        precondition(session.review.entries.map { $0.line.id } == [three.id])
        session.nextCaption()
        precondition(session.current?.id == repeated.id && session.canGoBack && session.canGoForward)
        session.previousCaption()
        session.previousCaption()
        precondition(session.current?.id == one.id)
        session.delete(three.id)
        session.delete(one.id)
        precondition(session.current?.id == repeated.id && session.review.entries.last?.line.id == three.id)
        session.nextCaption()
        precondition(session.current?.id == three.id && session.followingLive)

        // One held line may outlive the 30 most recent sentences, but the
        // backlog stays bounded even when the reader doesn't finish studying.
        session.holdCaption(three.id)
        for i in 4...70 { engine.emit(.caption(line(i))) }
        try await wait { session.review.entries.last?.line.caption.english == "Thanks #70" }
        precondition(session.current?.id == three.id && session.newerCount == 30 && !session.canGoBack)
        session.nextCaption()
        precondition(session.current?.english == "Thanks #41" && session.captionCount == 30)
        session.backToLive()
        precondition(session.current?.english == "Thanks #70" && session.newerCount == 0)
        session.previousCaption()
        engine.final = line(71)
        session.stop()
        try await wait { !session.active }
        precondition(session.current?.id == engine.final?.id && session.followingLive)
        precondition(!session.canGoBack && session.captionCount == 1)
        precondition(!session.showsCaptionNavigation)
        precondition(session.reviewSnapshot()?.entries.map { $0.line.id } == [engine.final!.id])
        print("Live rewind, word hold, bounded arrivals and final-caption retention passed")
    }

    static func checkRetainedNavigation(store: TranscriptStore) async throws {
        var engine: TestEngine!
        let source = TestSource()
        let session = Session(store: store, makeEngine: { handler in
            engine = TestEngine(handler)
            return engine
        }, makeSource: { source })
        session.keepTranscript = true
        session.toggle()
        try await wait { session.phase == .live }
        let first = line(1), second = line(2, lagMs: 0), third = line(3, lagMs: 5000)
        engine.emit(.caption(first))
        try await wait { session.current?.id == first.id }
        session.holdCaption(first.id)
        engine.emit(.caption(second))
        engine.emit(.caption(third))
        try await wait { session.captionCount == 3 }
        // Timestamp clamping follows the incoming stream, never the older selection.
        let entries = session.review.entries
        precondition(entries[2].line.timestamp == entries[1].line.timestamp)
        session.toggleFlag(first.id)
        precondition(session.currentFlagged)
        session.nextCaption()
        session.toggleFlag(first.id)
        precondition(!session.currentFlagged && session.review.entries[0].flagged)
        engine.final = line(4)
        session.stop()
        precondition(session.showsCaptionNavigation)
        try await wait { !session.active }
        precondition(session.showsCaptionNavigation)
        precondition(session.current?.id == second.id && session.newerCount == 2)
        session.delete(second.id)
        precondition(session.current?.id == third.id && session.captionCount == 3)
        precondition(session.reviewSnapshot()?.entries.map(\.number) == [1, 3, 4])
        session.previousCaption()
        precondition(session.currentFlagged && session.current?.id == first.id)
        try await checkUnsuccessfulStarts(session, source: source) { engine }
        precondition(session.current?.id == first.id && session.newerCount == 2)
        session.toggle()
        try await wait { session.phase == .live }
        precondition(session.followingLive && session.captionCount == 0 && session.current == nil)
        session.stop()
        try await wait { !session.active }
        print("Retained sentence navigation, selected flags, deletion and restart passed")
    }

    static func main() async throws {
        let name = "LanternTests-" + UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        let store = TranscriptStore(directory: root.appendingPathComponent("Sessions"))
        defer {
            try? FileManager.default.removeItem(at: root)
        }
        try await checkSilentSession(store: store)
        try await checkConnectionTimeout(store: store)
        try await checkInFlow(store: store)
        try await checkLiveRewind(store: store)
        try await checkRetainedNavigation(store: store)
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
        precondition(session.line == nil && session.current == nil && session.issue == nil && !session.needsAccess)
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
        source.interrupt?(testError("Capture ended"))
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
        precondition(session.line?.id == spoken.id && session.currentFlagged)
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

        try await checkExpiry(store: store, keepTranscript: false)
        try await checkExpiry(store: store, keepTranscript: true)
        try checkLegacyCaption(store: store)
        print("Latest-only retention, opt-in review, flags, warnings, restarts, timestamps, final caption, deletion and expiry passed")
    }

    static func checkExpiry(store: TranscriptStore, keepTranscript: Bool) async throws {
        var engine: TestEngine!
        let session = Session(store: store, lifetime: 0.8, makeEngine: { handler in
            engine = TestEngine(handler)
            return engine
        }, makeSource: { TestSource() })
        session.keepTranscript = keepTranscript
        session.toggle()
        try await wait { session.phase == .live }
        engine.emit(.caption(line(1)))
        try await wait { session.current?.english == "Thanks #1" }
        try await Task.sleep(for: .milliseconds(400))
        engine.emit(.caption(line(2)))
        try await wait { session.current?.english == "Thanks #2" }
        precondition(session.review.entries.count == (keepTranscript ? 2 : 1) && session.reviewSnapshot() == nil)
        session.previousCaption()
        precondition(session.current?.english == "Thanks #1" && !session.followingLive)
        // Holding a line cannot keep it alive after its expiry deadline.
        try await wait { session.captionCount == 1 }
        precondition(session.active && session.current?.english == "Thanks #2" && session.followingLive)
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
