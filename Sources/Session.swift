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
    func start(onPCM: @escaping (Data) -> Void, onError: @escaping (Error) -> Void) async throws
    func stop() async
}

extension CaptionWorker: SpeechEngine {}
extension SystemAudio: PlaybackSource {}

/// Owns one worker and one audio source per listening attempt. All callbacks
/// returning to the main actor must still belong to the current session ID.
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
    @Published private(set) var issue: String?
    @Published private(set) var needsAccess = false
    @Published private(set) var warning: String?
    @Published private(set) var hasSound = false
    @Published private(set) var checkIn: ListeningLimit.Window?
    @Published private(set) var stoppedForInactivity = false
    @Published var keepTranscript = false
    @Published private(set) var exporting = false
    private(set) var review = ReviewBuffer()
    // Opted-in sessions navigate the review directly. Otherwise keep only a
    // short viewing window, separate from the single line eligible for export.
    static let rewindLimit = 30
    private var recent: [HistoryLine] = []
    private var heldIndex: Int?
    let migrationFailed: Bool
    private let lifetime: Duration
    private var expiryTask: Task<Void, Never>?
    private let makeEngine: (@escaping (WorkerEvent) -> Void) -> SpeechEngine
    private let makeSource: () -> PlaybackSource
    private var started = Date()
    private var worker: SpeechEngine?
    private var capture: PlaybackSource?
    private var sessionID = UUID()
    private var warningTask: Task<Void, Never>?
    private let connectionTimeout: Duration
    private var timeout: Task<Void, Never>?
    private var quiet: Task<Void, Never>?
    private var soundUntil = ContinuousClock.now
    private var onStopped: (() -> Void)?
    private let timing: ListeningLimit.Timing
    private var limit: ListeningLimit?
    private var checkInTask: Task<Void, Never>?

    var active: Bool { worker != nil }
    var current: Caption? { line?.caption }

    init(store: TranscriptStore = TranscriptStore(), lifetime: TimeInterval = 24 * 60 * 60,
         timing: ListeningLimit.Timing = .init(),
         connectionTimeout: Duration = .seconds(60),
         makeEngine: @escaping (@escaping (WorkerEvent) -> Void) -> SpeechEngine = CaptionWorker.init,
         makeSource: @escaping () -> PlaybackSource = { SystemAudio() }) {
        self.timing = timing
        self.connectionTimeout = connectionTimeout
        self.lifetime = .seconds(lifetime)
        self.makeEngine = makeEngine
        self.makeSource = makeSource
        let migrated = store.migrateLegacy(now: Date(), lifetime: lifetime)
        migrationFailed = migrated.failed
        if let line = migrated.line { recent = [line] }
        expireHistory()
    }

    deinit { expiryTask?.cancel() }

    // MARK: - Displayed caption

    // A nil cursor follows incoming captions. A selected word can hold even
    // the newest caption before another one arrives. Positions are 1-based.
    var followingLive: Bool { heldIndex == nil }
    var captionCount: Int { review.wholeSession ? review.entries.count : recent.count }
    var captionPosition: Int { heldIndex.map { $0 + 1 } ?? captionCount }
    var newerCount: Int { captionCount - captionPosition }
    var canGoBack: Bool { captionPosition > 1 }
    var canGoForward: Bool { newerCount > 0 }

    var line: HistoryLine? {
        let index = captionPosition - 1
        guard index >= 0 else { return nil }
        return review.wholeSession ? review.entries[index].line : recent[index]
    }

    var currentFlagged: Bool {
        guard let line else { return false }
        if review.wholeSession { return review.entries[captionPosition - 1].flagged }
        return review.entries.last?.line.id == line.id && review.entries.last?.flagged == true
    }

    func holdCaption(_ id: UUID) {
        guard phase == .live || phase == .finishing, followingLive, line?.id == id else { return }
        select(captionPosition - 1)
    }

    func previousCaption() {
        guard canGoBack else { return }
        select(captionPosition - 2)
    }

    func nextCaption() {
        guard canGoForward else { return }
        select(newerCount == 1 ? nil : captionPosition)
    }

    func backToLive() {
        guard !followingLive else { return }
        select(nil)
    }

    private func select(_ index: Int?) {
        objectWillChange.send()
        heldIndex = index
        trimRewind()
    }

    /// Preserve the sentence being read even if it falls outside the last 30.
    /// Once the reader moves on, the extra sentence leaves memory immediately.
    private func trimRewind() {
        guard recent.count > Self.rewindLimit else { return }
        if heldIndex == 0 {
            if recent.count > Self.rewindLimit + 1 { recent.remove(at: 1) }
        } else {
            recent.removeFirst()
            if let heldIndex { self.heldIndex = heldIndex - 1 }
            scheduleExpiry()
        }
    }

    // MARK: - Retention and export

    func delete(_ id: UUID) {
        // The user may still have a menu open for a caption that was replaced.
        guard line?.id == id, !exporting else { return }
        objectWillChange.send()
        let index = captionPosition - 1
        if !review.wholeSession { recent.remove(at: index) }
        review.remove(id)
        // The next sentence slides under the cursor. At the end, follow live.
        heldIndex = index < captionCount - 1 ? index : nil
        scheduleExpiry()
    }

    func toggleFlag(_ id: UUID) {
        guard id == line?.id, !exporting else { return }
        objectWillChange.send()
        review.toggleFlag(id)
    }

    func reviewSnapshot() -> ReviewBuffer? {
        guard !active, phase == .paused, review.end != nil else { return nil }
        expireHistory()
        return review.entries.isEmpty ? nil : review
    }

    func exportReview(to url: URL) async throws {
        guard !exporting, let review = reviewSnapshot() else { throw ReviewExport.Failure.unavailable }
        exporting = true
        defer { exporting = false }
        let data = try await ReviewExport.data(for: review)
        // Expiry can run while the dictionary actor prepares the file.
        guard let current = reviewSnapshot(),
              current.entries.count == review.entries.count,
              current.entries.last?.line.id == review.entries.last?.line.id else {
            throw ReviewExport.Failure.unavailable
        }
        try Task.checkCancellation()
        try ReviewExport.save(data, to: url)
    }

    func clearHistory() {
        objectWillChange.send()
        expiryTask?.cancel()
        expiryTask = nil
        review = ReviewBuffer()
        recent.removeAll()
        heldIndex = nil
    }

    private var oldest: HistoryLine? {
        review.wholeSession ? review.entries.first?.line : recent.first
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        guard let recorded = oldest?.recorded else {
            expiryTask = nil
            return
        }
        let due = recorded + lifetime
        expiryTask = Task { [weak self] in
            try? await ContinuousClock().sleep(until: due)
            if !Task.isCancelled { self?.expireHistory() }
        }
    }

    func expireHistory() {
        let cutoff = ContinuousClock.now - lifetime
        if let oldest, oldest.recorded <= cutoff {
            objectWillChange.send()
            let before = captionCount
            review.expire(through: cutoff)
            recent.removeFirst(recent.prefix { $0.recorded <= cutoff }.count)
            if let heldIndex {
                let removed = before - captionCount
                self.heldIndex = heldIndex < removed ? nil : heldIndex - removed
            }
        }
        scheduleExpiry()
    }

    // MARK: - Startup and worker events

    func toggle() {
        guard !exporting else { return }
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
        case .ready: requestCapture()
        case .caption(let caption): display(caption)
        case .warning(let message): showWarning(message)
        case .error(let message): fail(message)
        case .finished: complete()
        }
    }

    private func requestCapture() {
        guard let worker, phase == .loading else { return }
        // A delayed ready event must never cancel the final phrase timeout.
        timeout?.cancel()
        phase = .requesting
        let source = makeSource()
        capture = source
        let id = sessionID
        // The capture service can stall after the worker is ready.
        timeout = Task {
            try? await Task.sleep(for: connectionTimeout)
            guard !Task.isCancelled, sessionID == id, phase == .requesting else { return }
            fail("Mac audio didn’t connect in time. Finish any macOS prompts and try again.")
        }
        Task { await listen(to: source, worker: worker, id: id) }
    }

    private func display(_ caption: Caption) {
        guard phase == .live || phase == .finishing else { return }
        // Show when the phrase was spoken. Variable recognition latency
        // must not move a caption behind an earlier one or before capture.
        let spoken = Date().addingTimeInterval(-Double(max(0, caption.lagMs)) / 1000)
        let latest = review.wholeSession ? review.entries.last?.line : recent.last
        let timestamp = max(started, latest?.timestamp ?? started, spoken)
        let incoming = HistoryLine(caption: caption, timestamp: timestamp)
        objectWillChange.send()
        review.append(incoming)
        if !review.wholeSession {
            recent.append(incoming)
            trimRewind()
        }
        if captionCount == 1 { scheduleExpiry() }
    }

    private func showWarning(_ message: String) {
        // The banner is throttled, but an opted-in review counts every notice.
        if phase == .live || phase == .finishing { review.notice(message) }
        if warning != nil { return }
        warning = message
        warningTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { warning = nil }
        }
    }

    // MARK: - Capture and listening limits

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
            }, onError: { [weak self] error in
                DispatchQueue.main.async {
                    guard let self, self.sessionID == id else { return }
                    if self.phase == .requesting { self.connectionFailed(error) }
                    else if self.phase == .live {
                        self.issue = error.localizedDescription
                        self.stop()
                    }
                }
            })
            guard sessionID == id, phase == .requesting else { await source.stop(); return }
            timeout?.cancel()
            // Keep the last caption available through model loading and
            // permission prompts. Only a successful capture replaces it.
            clearHistory()
            review = ReviewBuffer(wholeSession: keepTranscript)
            keepTranscript = false
            started = Date()
            phase = .live
            scheduleCheckIn()
        } catch {
            guard sessionID == id, phase == .requesting else { return }
            connectionFailed(error)
        }
    }

    // A screen preflight cannot tell us why audio capture failed. Preserve the
    // actual error whether it came from startCapture or its delegate.
    private func connectionFailed(_ error: Error) {
        let failure = error as NSError
        if failure.domain == SCStreamError.errorDomain &&
            failure.code == SCStreamError.Code.userDeclined.rawValue {
            needsAccess = true
            fail("macOS denied this attempt. Check Lantern in Privacy & Security → Screen & System Audio Recording.")
        } else {
            fail("\(failure.localizedDescription) (\(failure.domain) \(failure.code))")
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
        // Audio level updates arrive up to five times a second. Extend one
        // deadline during continuous speech instead of replacing the task.
        soundUntil = .now + .seconds(1)
        guard !hasSound else { return }
        hasSound = true
        quiet = Task { [weak self] in
            let clock = ContinuousClock()
            while let deadline = self?.soundUntil, clock.now < deadline {
                do { try await clock.sleep(until: deadline) }
                catch { return }
            }
            if !Task.isCancelled { self?.hasSound = false }
        }
    }

    // MARK: - Stop, drain and cleanup

    private func fail(_ message: String, reason: ReviewBuffer.End = .workerError) {
        issue = message
        complete(failure: reason)
    }

    // Stop capture first, then accept final captions until the worker has drained.
    func stop(completion: (() -> Void)? = nil) {
        guard active else { completion?(); return }
        if let completion { onStopped = completion }
        guard phase != .finishing else { return }
        endCheckIn()
        guard phase == .live, let worker, let source = capture else { complete(); return }
        review.stopCapture()
        phase = .finishing
        capture = nil
        let id = sessionID
        timeout = Task {
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled, id == sessionID, phase == .finishing {
                fail("The final phrase timed out.", reason: .finalPhraseTimeout)
            }
        }
        Task {
            await source.stop()
            if id == sessionID, phase == .finishing { worker.finish() }
        }
    }

    private func complete(failure: ReviewBuffer.End? = nil) {
        guard active else { return }
        // A cancelled or failed connection must leave the previous review intact.
        if phase == .live || phase == .finishing {
            let normal: ReviewBuffer.End = phase == .live ? .workerEnded : .stopped
            let stop: ReviewBuffer.End = stoppedForInactivity ? .inactivity : normal
            review.finish(failure ?? (issue != nil ? .interrupted : stop))
            if !review.wholeSession {
                // Include any final drained line, then release temporary text.
                heldIndex = nil
                recent = review.entries.map(\.line)
                scheduleExpiry()
            }
        }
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
        let completion = onStopped
        onStopped = nil
        completion?()
    }
}
