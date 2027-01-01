import AVFoundation
import Foundation

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private final class Events {
    private let lock = NSLock()
    private var started: TimeInterval?
    private var failed: String?
    let ready = DispatchSemaphore(value: 0)
    let done = DispatchSemaphore(value: 0)

    func start(_ now: TimeInterval) {
        lock.withLock { started = now }
    }

    func log(_ kind: String, _ fields: [String: Any] = [:]) {
        lock.withLock {
            var row = fields
            row["type"] = kind
            row["timeMs"] = started.map { Int(((ProcessInfo.processInfo.systemUptime - $0) * 1000).rounded()) } ?? 0
            do {
                var data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes])
                data.append(10)
                try FileHandle.standardOutput.write(contentsOf: data)
            } catch {
                failed = error.localizedDescription
            }
        }
    }

    func check() throws {
        if let text = lock.withLock({ failed }) { throw Failure(text) }
    }

    func receive(_ event: WorkerEvent) {
        switch event {
        case .ready:
            log("ready")
            ready.signal()
        case .warning(let text):
            log("warning", ["message": text])
        case .caption(let line):
            var data: [String: Any] = [
                "english": line.english, "chinese": line.chinese, "pinyin": line.pinyin,
                "lagMs": line.lagMs, "sourceLanguage": line.sourceLanguage ?? "unknown"
            ]
            // Keep raw recognition separate from the visible English gloss.
            data["sourceText"] = line.sourceText
            data["recognizer"] = line.recognizer
            data["speechDurationMs"] = line.speechDurationMs
            data["mergedPhrases"] = line.mergedPhrases
            if let literal = line.literal { data["literal"] = literal }
            log("caption", data)
        case .finished:
            log("finished")
            done.signal()
        case .error(let text):
            lock.withLock { failed = text }
            log("error", ["message": text])
            ready.signal()
            done.signal()
        }
    }
}

@main enum Reader {
    // Decode before starting the clock. This measures the caption worker,
    // excluding video rendering, speaker output and system capture.
    static func read(_ url: URL) async throws -> Data {
        let asset = AVURLAsset(url: url)
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty,
              let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw Failure("Expected a video with an audio track")
        }
        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000.0, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { throw Failure("AVAssetReader cannot add audio") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure("AVAssetReader failed to start") }
        var pcm = Data()
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { throw Failure("Missing PCM block") }
            let length = CMBlockBufferGetDataLength(block)
            guard length > 0 else { continue }
            guard pcm.count + length <= 32000 * 1800 else { throw Failure("Video exceeds 30 minutes") }
            var part = Data(count: length)
            let copied = part.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            guard copied == kCMBlockBufferNoErr else { throw Failure("PCM transfer failed") }
            pcm.append(part)
        }
        guard reader.status == .completed && !pcm.isEmpty else {
            throw reader.error ?? Failure("AVAssetReader did not complete")
        }
        return pcm
    }

    static func stream(_ pcm: Data, resources: URL) throws {
        let events = Events()
        let worker = CaptionWorker(event: events.receive)
        try worker.start(resources: resources)
        defer { worker.stop() }
        guard events.ready.wait(timeout: .now() + 150) == .success else { throw Failure("Worker startup timeout") }
        try events.check()
        let base = ProcessInfo.processInfo.systemUptime
        events.start(base)
        events.log("start", ["pcmSamples": pcm.count / 2, "durationMs": pcm.count / 32])
        // Feed 10 ms at a time on an absolute schedule, avoiding accumulated drift.
        for begin in stride(from: 0, to: pcm.count, by: 320) {
            let end = min(begin + 320, pcm.count)
            let due = base + Double(end) / 32000
            Thread.sleep(forTimeInterval: max(0, due - ProcessInfo.processInfo.systemUptime))
            try events.check()
            worker.send(pcm.subdata(in: begin..<end))
        }
        events.log("eof")
        Thread.sleep(forTimeInterval: 2.5)
        events.log("finishRequested")
        worker.finish()
        guard events.done.wait(timeout: .now() + 15) == .success else { throw Failure("Worker drain timeout") }
        try events.check()
    }

    static func main() async {
        do {
            let args = CommandLine.arguments
            guard args.count == 4, ["play", "decode"].contains(args[1]) else {
                throw Failure("Specify play or decode, input video and destination")
            }
            let input = URL(fileURLWithPath: args[2])
            let dest = URL(fileURLWithPath: args[3]).standardizedFileURL
            guard input.pathExtension == "mp4",
                  try input.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw Failure("Expected a regular .mp4 fixture")
            }
            let pcm = try await read(input)
            if args[1] == "decode" {
                guard dest.pathExtension == "pcm" else { throw Failure("Supply a new .pcm destination") }
                try pcm.write(to: dest, options: .withoutOverwriting)
            } else {
                guard FileManager.default.fileExists(atPath: dest.appendingPathComponent("worker.py").path) else {
                    throw Failure("Expected the Resources directory of a trusted Lantern build")
                }
                try stream(pcm, resources: dest)
            }
        } catch {
            FileHandle.standardError.write(Data(("\(error)\n").utf8))
            exit(1)
        }
    }
}
