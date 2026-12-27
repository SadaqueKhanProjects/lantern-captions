import AppKit
import Combine
import ScreenCaptureKit

protocol SpeechEngine: AnyObject {
    func start(resources: URL) throws
    func send(_ audio: Data)
    func finish()
    func stop()
}

@MainActor protocol PlaybackSource: AnyObject {
    func start(onPCM: @escaping (Data) -> Void, onError: @escaping (String) -> Void) async throws
    func stop() async
}

extension CaptionWorker: SpeechEngine {}
extension SystemAudio: PlaybackSource {}

struct RecentSession: Identifiable {
    let id: UUID
    let started: Date
    var lines: [HistoryLine]
}

@MainActor
final class Session: ObservableObject {
    enum Phase: String {
        case idle = "Mac audio"
        case loading = "Loading models…"
        case requesting = "Connecting…"
        case live = "Listening"
        case finishing = "Finishing…"
        case paused = "Stopped"
    }

    @Published private(set) var phase = Phase.idle
    @Published private var liveLines: [HistoryLine] = []
    @Published private(set) var recent: [RecentSession] = []
    @Published private(set) var issue: String?
    @Published private(set) var needsAccess = false
    @Published private(set) var warning: String?
    @Published private(set) var hasSound = false
    @Published private(set) var checkIn: ListeningLimit.Window?
    @Published private(set) var stoppedForInactivity = false
    let migrationFailed: Bool
    private let lifetime: Duration
    private var expiryTask: Task<Void, Never>?
    private let makeEngine: (@escaping (WorkerEvent) -> Void) -> SpeechEngine
    private let makeSource: () -> PlaybackSource
    private var started = Date()
    private var startUptime = ProcessInfo.processInfo.systemUptime
    private var worker: SpeechEngine?
    private var capture: PlaybackSource?
    private var sessionID = UUID()
    private var warningTask: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var quiet: Task<Void, Never>?
    private var onStopped: (() -> Void)?
    private let timing: ListeningLimit.Timing
    private var limit: ListeningLimit?
    private var checkInTask: Task<Void, Never>?

    var active: Bool { worker != nil }
    var latestID: UUID? { !active && sessionID == recent.first?.id ? sessionID : nil }
    var lines: [HistoryLine] { latestID == nil ? liveLines : recent.first?.lines ?? [] }
    var current: Caption? { lines.last?.caption }

    init(store: TranscriptStore = TranscriptStore(), lifetime: TimeInterval = 24 * 60 * 60,
         timing: ListeningLimit.Timing = .init(),
         makeEngine: @escaping (@escaping (WorkerEvent) -> Void) -> SpeechEngine = CaptionWorker.init,
         makeSource: @escaping () -> PlaybackSource = { SystemAudio() }) {
        self.timing = timing
        self.lifetime = .seconds(lifetime)
        self.makeEngine = makeEngine
        self.makeSource = makeSource
        // Older versions wrote files. Import only unexpired lines and preserve
        // their age when switching from a file timestamp to the session clock.
        let now = Date()
        let instant = ContinuousClock.now
        let migrated = store.migrateLegacy(now: now, lifetime: lifetime)
        migrationFailed = migrated.failed
        recent = migrated.sessions.map { item in
            let lines = item.lines.map { line in
                let age = max(0, now.timeIntervalSince(item.started) - Double(line.offset))
                return HistoryLine(offset: line.offset, caption: line.caption, recorded: instant - .seconds(age))
            }
            return RecentSession(id: item.id, started: item.started, lines: lines)
        }
        expireHistory()
    }

    deinit { expiryTask?.cancel() }

    func delete(_ id: UUID) {
        recent.removeAll { $0.id == id }
        scheduleExpiry()
    }

    func clearHistory() {
        expiryTask?.cancel()
        expiryTask = nil
        liveLines.removeAll()
        recent.removeAll()
    }

    // One wake-up for the earliest caption, even with History closed or
    // playback paused. A check-in never extends the life of earlier text.
    private func scheduleExpiry() {
        expiryTask?.cancel()
        var oldest = liveLines.first?.recorded
        for item in recent {
            guard let first = item.lines.first else { continue }
            oldest = min(oldest ?? first.recorded, first.recorded)
        }
        guard let oldest else { expiryTask = nil; return }
        let due = oldest + lifetime
        expiryTask = Task { [weak self] in
            try? await ContinuousClock().sleep(until: due)
            if !Task.isCancelled { self?.expireHistory() }
        }
    }

    func expireHistory() {
        let cutoff = ContinuousClock.now - lifetime
        if let first = liveLines.first, first.recorded <= cutoff {
            liveLines.removeAll { $0.recorded <= cutoff }
        }
        for index in recent.indices.reversed() {
            if let first = recent[index].lines.first, first.recorded <= cutoff {
                recent[index].lines.removeAll { $0.recorded <= cutoff }
            }
            if recent[index].lines.isEmpty { recent.remove(at: index) }
        }
        scheduleExpiry()
    }

    func toggle() {
        if active { stop() } else { start() }
    }

    private func start() {
        guard let resources = Bundle.main.resourceURL else { return }
        stoppedForInactivity = false
        issue = nil
        needsAccess = false
        let id = UUID()
        sessionID = id
        let engine = makeEngine { [weak self] event in
            DispatchQueue.main.async {
                guard let self, self.active, id == self.sessionID else { return }
                self.receive(event)
            }
        }
        worker = engine
        phase = .loading
        do {
            try engine.start(resources: resources)
            timeout = Task {
                try? await Task.sleep(for: .seconds(CaptionWorker.startupSeconds))
                if !Task.isCancelled && id == sessionID && phase == .loading {
                    fail("Loading timed out. Reopen Lantern and try again.")
                }
            }
        } catch {
            fail("Couldn’t start the language engine. Reinstall Lantern and try again.")
        }
    }

    private func receive(_ event: WorkerEvent) {
        switch event {
        case .ready:
            timeout?.cancel()
            guard let worker, phase == .loading else { return }
            phase = .requesting
            let source = makeSource()
            capture = source
            let id = sessionID
            Task { await listen(to: source, worker: worker, id: id) }
        case .caption(let line):
            let elapsed = ProcessInfo.processInfo.systemUptime - startUptime - Double(line.lagMs) / 1000
            let offset = max(liveLines.last?.offset ?? 0, Int(elapsed))
            liveLines.append(HistoryLine(offset: offset, caption: line))
            if liveLines.count == 1 { scheduleExpiry() }
        case .finished:
            complete()
        case .error(let message):
            fail(message)
        case .warning(let message):
            if warning != nil { return }
            warning = message
            warningTask = Task {
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { warning = nil }
            }
        }
    }

    private func listen(to source: PlaybackSource, worker: SpeechEngine, id: UUID) async {
        guard sessionID == id, phase == .requesting else { return }
        let gate = ListeningLimit()
        limit = gate
        do {
            var nextSample: TimeInterval = 0
            try await source.start(onPCM: { [weak self] pcm in
                guard gate.forward({ worker.send(pcm) }) else { return }
                let now = ProcessInfo.processInfo.systemUptime
                guard now >= nextSample else { return }
                nextSample = now + 0.2
                let audible = pcm.withUnsafeBytes { bytes in
                    bytes.bindMemory(to: Int16.self).contains { $0.magnitude > 95 }
                }
                if audible {
                    DispatchQueue.main.async {
                        guard let self, self.sessionID == id, self.phase == .live else { return }
                        self.showSound()
                    }
                }
            }, onError: { [weak self] message in
                DispatchQueue.main.async {
                    guard let self, self.sessionID == id else { return }
                    if self.phase == .requesting { self.fail(message) }
                    if self.phase == .live {
                        self.issue = message
                        self.stop()
                    }
                }
            })
            guard sessionID == id, phase == .requesting else { await source.stop(); return }
            started = Date()
            startUptime = ProcessInfo.processInfo.systemUptime
            phase = .live
            scheduleCheckIn()
        } catch {
            guard sessionID == id, phase == .requesting else { return }
            if (error as NSError).code == SCStreamError.Code.userDeclined.rawValue || !CGPreflightScreenCaptureAccess() {
                needsAccess = true
                fail("Allow Lantern in Privacy & Security → Screen & System Audio Recording, then quit and reopen Lantern.")
            } else {
                fail(error.localizedDescription)
            }
        }
    }

    private func scheduleCheckIn(replacing previous: ListeningLimit.Window? = nil) {
        guard let window = limit?.schedule(timing, replacing: previous) else {
            stopForInactivity()
            return
        }
        checkInTask?.cancel()
        checkIn = nil
        let id = sessionID
        checkInTask = Task { [weak self] in
            let clock = ContinuousClock()
            do {
                try await clock.sleep(until: window.prompt)
                guard !Task.isCancelled, self?.sessionID == id, self?.phase == .live else { return }
                if clock.now < window.deadline {
                    self?.checkIn = window
                    try await clock.sleep(until: window.deadline)
                }
                guard !Task.isCancelled, self?.sessionID == id, self?.phase == .live else { return }
                self?.stopForInactivity()
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled, self?.sessionID == id { self?.stopForInactivity() }
            }
        }
    }

    func respond(to window: ListeningLimit.Window, keepListening: Bool) {
        guard phase == .live, checkIn == window else { return }
        if keepListening { scheduleCheckIn(replacing: window) } else { stop() }
    }

    private func stopForInactivity() {
        stoppedForInactivity = true
        stop()
    }

    private func endCheckIn() {
        limit?.close()
        limit = nil
        checkInTask?.cancel()
        checkInTask = nil
        checkIn = nil
    }

    private func showSound() {
        if !hasSound { hasSound = true }
        quiet?.cancel()
        quiet = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { hasSound = false }
        }
    }

    private func fail(_ message: String) {
        issue = message
        complete()
    }

    // Stop capture first, then accept final captions until the worker has drained.
    func stop(completion: (() -> Void)? = nil) {
        guard active else { completion?(); return }
        if let completion { onStopped = completion }
        guard phase != .finishing else { return }
        endCheckIn()
        guard phase == .live, let worker, let source = capture else { complete(); return }
        phase = .finishing
        capture = nil
        let id = sessionID
        timeout = Task {
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled, id == sessionID, phase == .finishing {
                fail("The final phrase timed out. Earlier captions are still in History.")
            }
        }
        Task {
            await source.stop()
            if id == sessionID, phase == .finishing { worker.finish() }
        }
    }

    private func complete() {
        guard active else { return }
        endCheckIn()
        timeout?.cancel()
        warningTask?.cancel()
        quiet?.cancel()
        hasSound = false
        warning = nil
        if let source = capture { Task { await source.stop() } }
        capture = nil
        worker?.stop()
        if !liveLines.isEmpty {
            recent.insert(RecentSession(id: sessionID, started: started, lines: liveLines), at: 0)
            liveLines = []
        }
        worker = nil
        phase = .paused
        let completion = onStopped
        onStopped = nil
        completion?()
    }
}
