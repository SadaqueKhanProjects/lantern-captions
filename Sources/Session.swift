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
    @Published private(set) var lines: [HistoryLine] = []
    @Published private(set) var saved: [SavedSession] = []
    @Published private(set) var lastSaved: SavedSession?
    @Published private(set) var saveFailed = false
    @Published private(set) var listFailed = false
    @Published private(set) var issue: String?
    @Published private(set) var needsAccess = false
    @Published private(set) var warning: String?
    @Published private(set) var hasSound = false
    @Published private(set) var checkIn: ListeningLimit.Window?
    @Published private(set) var stoppedForInactivity = false
    @Published var autosave: Bool {
        didSet { defaults.set(autosave, forKey: "saveSessions") }
    }

    private let defaults: UserDefaults
    private let store: TranscriptStore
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
    var current: Caption? { lines.last?.caption }

    init(store: TranscriptStore = TranscriptStore(), defaults: UserDefaults = .standard,
         timing: ListeningLimit.Timing = .init(),
         makeEngine: @escaping (@escaping (WorkerEvent) -> Void) -> SpeechEngine = CaptionWorker.init,
         makeSource: @escaping () -> PlaybackSource = { SystemAudio() }) {
        self.store = store
        self.timing = timing
        self.defaults = defaults
        self.autosave = defaults.object(forKey: "saveSessions") as? Bool ?? true
        self.makeEngine = makeEngine
        self.makeSource = makeSource
        refresh()
    }

    func refresh() {
        do {
            saved = try store.list()
            listFailed = false
        } catch {
            saved = []
            listFailed = true
        }
    }

    func read(_ item: SavedSession) throws -> [HistoryLine] { try store.read(item) }

    func delete(_ item: SavedSession) throws {
        try store.delete(item)
        saved.removeAll { $0.id == item.id }
        if item.id == lastSaved?.id { clear() }
    }

    func clear() {
        guard !active else { return }
        lastSaved = nil
        lines.removeAll()
        saveFailed = false
    }

    func retrySave() {
        guard saveFailed && !active else { return }
        save()
    }

    private func save() {
        guard !lines.isEmpty, lastSaved == nil else { return }
        do {
            lastSaved = try store.save(id: sessionID, started: started, lines: lines)
            saveFailed = false
            refresh()
        } catch {
            saveFailed = true
        }
    }

    func toggle() {
        if active { stop() } else { start() }
    }

    private func start() {
        guard !saveFailed, let resources = Bundle.main.resourceURL else { return }
        clear()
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
            let offset = max(lines.last?.offset ?? 0, Int(elapsed))
            lines.append(HistoryLine(offset: offset, caption: line))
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
        worker = nil
        phase = .paused
        if autosave { save() }
        let completion = onStopped
        onStopped = nil
        completion?()
    }
}
