import AppKit
import Combine
import ScreenCaptureKit

@MainActor
final class Session: ObservableObject {
    enum Phase: String {
        case idle = "Mac audio"
        case loading = "Loading models…"
        case requesting = "Connecting…"
        case live = "Listening"
        case paused = "Paused"
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var captions: [Caption] = []
    @Published private(set) var current: Caption?
    @Published private(set) var issue: String?
    @Published private(set) var needsAccess = false
    @Published private(set) var warning: String?
    @Published private(set) var hasSound = false

    private var worker: CaptionWorker?
    private var capture: SystemAudio?
    private var sessionID = UUID()
    private var warningTask: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var quiet: Task<Void, Never>?
    var active: Bool { worker != nil }

    func toggle() {
        if active { stop() } else { start() }
    }

    func clear() {
        current = nil
        captions.removeAll()
    }

    private func start() {
        guard let resources = Bundle.main.resourceURL else { return }
        current = nil
        issue = nil
        needsAccess = false
        let id = UUID()
        sessionID = id
        let engine = CaptionWorker { [weak self] event in
            DispatchQueue.main.async {
                guard let self, id == self.sessionID else { return }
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
            let source = SystemAudio()
            capture = source
            let id = sessionID
            Task { await listen(to: source, worker: worker, id: id) }
        case .caption(let line):
            current = line
            captions.append(line)
            if captions.count > 50 { captions.removeFirst() }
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

    private func listen(to source: SystemAudio, worker: CaptionWorker, id: UUID) async {
        do {
            // Only the serial capture queue accesses this meter.
            var nextSample: TimeInterval = 0
            try await source.start(onPCM: { [weak self] pcm in
                worker.send(pcm)
                let now = ProcessInfo.processInfo.systemUptime
                guard now >= nextSample else { return }
                nextSample = now + 0.2
                let audible = pcm.withUnsafeBytes { bytes in
                    bytes.bindMemory(to: Int16.self).contains { $0.magnitude > 95 }
                }
                if audible {
                    DispatchQueue.main.async {
                        guard let self, self.sessionID == id else { return }
                        self.showSound()
                    }
                }
            }, onError: { [weak self] message in
                DispatchQueue.main.async {
                    guard let self, self.sessionID == id else { return }
                    self.fail(message)
                }
            })
            guard sessionID == id else { await source.stop(); return }
            phase = .live
        } catch {
            guard sessionID == id else { return }
            if (error as NSError).code == SCStreamError.Code.userDeclined.rawValue || !CGPreflightScreenCaptureAccess() {
                needsAccess = true
                fail("Allow Lantern in Privacy & Security → Screen & System Audio Recording, then quit and reopen Lantern.")
            } else {
                fail(error.localizedDescription)
            }
        }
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
        stop()
        issue = message
    }

    func stop() {
        sessionID = UUID()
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
    }
}
