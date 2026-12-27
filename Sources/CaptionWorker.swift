import Foundation

struct Caption: Decodable, Identifiable {
    let id = UUID()
    let english: String
    let chinese: String
    let pinyin: String
    let lagMs: Int

    private enum CodingKeys: String, CodingKey { case english, chinese, pinyin, lagMs }
}

enum WorkerEvent: Decodable {
    case ready, caption(Caption), warning(String), error(String)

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
    private let slots = DispatchSemaphore(value: 20)
    private let event: (WorkerEvent) -> Void

    init(event: @escaping (WorkerEvent) -> Void) {
        self.event = event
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
        DispatchQueue.global(qos: .userInitiated).async { [output, event] in
            let decoder = JSONDecoder()
            var pending = Data()
            while true {
                let block = output.fileHandleForReading.availableData
                if block.isEmpty { break }
                pending.append(block)
                while let newline = pending.firstIndex(of: 10) {
                    guard let next = try? decoder.decode(WorkerEvent.self, from: pending[..<newline]) else {
                        event(.error("Couldn’t read a caption. Restart listening."))
                        return
                    }
                    event(next)
                    pending.removeSubrange(...newline)
                }
                if pending.count > 65536 { break }
            }
            event(.error("The language engine stopped. Restart listening or run setup again."))
        }
    }

    // Never wait on a slow inference process from the audio callback.
    func send(_ audio: Data) {
        guard slots.wait(timeout: .now()) == .success else {
            event(.warning("Skipped some audio to catch up with playback."))
            return
        }
        writer.async { [slots, input] in
            defer { slots.signal() }
            try? input.fileHandleForWriting.write(contentsOf: audio)
        }
    }

    func stop() {
        if process.isRunning { process.terminate() }
        writer.async { [input] in try? input.fileHandleForWriting.close() }
    }
}
