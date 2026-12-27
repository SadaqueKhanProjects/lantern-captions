import Foundation

// Exercise the same Swift pipes and installed resources as a live listening session.
// The fixture is synthesized locally and never played through the speakers.
@main
enum PlaybackTests {
    static func main() throws {
        let resources = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let speech = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        precondition(speech.count > 32000, "Speech synthesis produced no usable audio")
        let ready = DispatchSemaphore(value: 0)
        let received = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        // CI captures stdout through a pipe. Keep timing and warning evidence
        // even when a missed deadline triggers a precondition below.
        let worker = CaptionWorker { event in
            defer { fflush(stdout) }
            switch event {
            case .ready: ready.signal()
            case .caption(let line):
                precondition(!line.english.isEmpty && !line.pinyin.isEmpty && !line.chinese.isEmpty)
                print("\(line.lagMs) ms    \(line.english)    \(line.chinese)    \(line.pinyin)")
                received.signal()
            case .finished: finished.signal()
            case .warning(let message): print(message)
            case .error(let message): print(message)
            }
        }
        try worker.start(resources: resources)
        defer { worker.stop() }
        precondition(ready.wait(timeout: .now() + .seconds(CaptionWorker.startupSeconds)) == .success, "Worker startup failed")
        let start = ProcessInfo.processInfo.systemUptime
        for index in stride(from: 0, to: speech.count, by: 320) {
            worker.send(speech.subdata(in: index..<min(index + 320, speech.count)))
            let due = start + Double(index + 320) / 32000
            Thread.sleep(forTimeInterval: max(0, due - ProcessInfo.processInfo.systemUptime))
        }
        // Leave the pipe open to simulate a paused player.
        Thread.sleep(forTimeInterval: 2.5)
        for count in 0..<3 {
            precondition(received.wait(timeout: .now()) == .success,
                         "Received \(count) of 3 required captions before the playback deadline")
        }
        worker.finish()
        precondition(finished.wait(timeout: .now() + 15) == .success, "Worker did not finish cleanly")
        print("Streaming playback passed")
    }
}
