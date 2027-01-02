import Foundation

struct Caption: Codable, Identifiable, Sendable {
    let id = UUID()
    let english: String
    let chinese: String
    let pinyin: String
    let lagMs: Int
    let literal: String?
    let sourceLanguage: String?
    // Local review metadata. Older workers and migrated lines may lack it.
    let sourceText: String?
    let recognizer: String?
    let alternatives: [String]?
    let contextAdjusted: Bool?
    let englishScore: Double?
    let koreanScore: Double?
    let chineseScore: Double?
    let speechDurationMs: Int?
    let mergedPhrases: Int?

    init(english: String, chinese: String, pinyin: String, lagMs: Int, literal: String? = nil,
         sourceLanguage: String? = nil, sourceText: String? = nil, recognizer: String? = nil) {
        self.english = english
        self.chinese = chinese
        self.pinyin = pinyin
        self.lagMs = lagMs
        self.literal = literal
        self.sourceLanguage = sourceLanguage
        self.sourceText = sourceText
        self.recognizer = recognizer
        alternatives = nil
        contextAdjusted = nil
        englishScore = nil
        koreanScore = nil
        chineseScore = nil
        speechDurationMs = nil
        mergedPhrases = nil
    }

    private enum CodingKeys: String, CodingKey {
        case english, chinese, pinyin, lagMs, literal, sourceLanguage
        case sourceText, recognizer, alternatives, contextAdjusted, englishScore, koreanScore, chineseScore
        case speechDurationMs, mergedPhrases
    }
}

enum WorkerEvent: Decodable {
    case ready, caption(Caption), warning(String), error(String), finished

    private enum CodingKeys: CodingKey { case type, message }
    private enum Kind: String, Decodable { case ready, caption, warning, error }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        switch try fields.decode(Kind.self, forKey: .type) {
        case .ready: self = .ready
        case .caption: self = .caption(try Caption(from: decoder))
        case .warning: self = .warning(try fields.decode(String.self, forKey: .message))
        case .error: self = .error(try fields.decode(String.self, forKey: .message))
        }
    }
}

/// One process and one pair of anonymous pipes per listening session.
final class CaptionWorker {
    // First use of the portable Intel runtime can include system checks of native libraries.
    #if arch(x86_64)
    static let startupSeconds = 150
    #else
    static let startupSeconds = 45
    #endif

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let writer = DispatchQueue(label: "lantern.audio.write", qos: .userInitiated)
    private let events = DispatchQueue(label: "lantern.worker.events", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 20)
    private let event: (WorkerEvent) -> Void
    private enum State { case open, finishing, drained, stopped }
    private let lock = NSLock()
    private var state = State.open

    init(event: @escaping (WorkerEvent) -> Void) {
        self.event = event
    }

    // Writes can fail while stdout is delivering a caption or EOF. Queue the
    // callbacks in acceptance order so a terminal event is always last.
    private func deliver(_ next: WorkerEvent) {
        lock.withLock {
            guard state != .stopped else { return }
            switch next {
            case .error, .finished: state = .stopped
            case .ready, .caption, .warning: break
            }
            events.async { [event] in event(next) }
        }
    }

    private func engineStopped() {
        deliver(.error("The language engine stopped. Restart listening or run setup again."))
    }

    func start(resources: URL) throws {
        // The downloadable build carries its own interpreter and standard library.
        // Local developer builds can still use their configured Python installation.
        let runtime = resources.appendingPathComponent("runtime/bin/python3.11")
        if FileManager.default.isExecutableFile(atPath: runtime.path) {
            process.executableURL = runtime
        } else {
            let path = try String(contentsOf: resources.appendingPathComponent("python-path"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            process.executableURL = URL(fileURLWithPath: path)
        }
        process.arguments = ["-I", "-B", "-S", resources.appendingPathComponent("worker.py").path,
                             "--models", resources.appendingPathComponent("models").path]
        process.currentDirectoryURL = resources
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // A child exiting while a write is in flight should never terminate the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let decoder = JSONDecoder()
            var pending = Data()
            while true {
                let block = output.fileHandleForReading.availableData
                if block.isEmpty { break }
                pending.append(block)
                while let newline = pending.firstIndex(of: 10) {
                    guard let next = try? decoder.decode(WorkerEvent.self, from: pending[..<newline]) else {
                        deliver(.error("Couldn’t read a caption. Restart listening."))
                        return
                    }
                    deliver(next)
                    if case .error = next { return }
                    pending.removeSubrange(...newline)
                }
                if pending.count > 65536 { break }
            }
            // EOF is only successful when our queued writes and close succeeded,
            // the final line was complete and the worker exited normally.
            if pending.isEmpty && lock.withLock({ state == .drained }) {
                process.waitUntilExit()
                if process.terminationReason == .exit && process.terminationStatus == 0 {
                    deliver(.finished)
                    return
                }
            }
            engineStopped()
        }
    }

    // Never wait on a slow inference process from the audio callback.
    func send(_ audio: Data) {
        lock.lock()
        guard state == .open else { lock.unlock(); return }
        guard slots.wait(timeout: .now()) == .success else {
            lock.unlock()
            deliver(.warning("Skipped some audio to catch up with playback."))
            return
        }
        writer.async { [self] in
            defer { slots.signal() }
            do { try input.fileHandleForWriting.write(contentsOf: audio) }
            catch { engineStopped() }
        }
        lock.unlock()
    }

    /// Close stdin after all accepted audio. Captions keep arriving until .finished.
    func finish() {
        lock.withLock {
            guard state == .open else { return }
            state = .finishing
            writer.async { [self] in
                do {
                    try lock.withLock {
                        guard state == .finishing else { return }
                        try input.fileHandleForWriting.close()
                        state = .drained
                    }
                } catch { engineStopped() }
            }
        }
    }

    func stop() {
        lock.withLock { state = .stopped }
        if process.isRunning { process.terminate() }
        writer.async { [input] in try? input.fileHandleForWriting.close() }
    }
}
