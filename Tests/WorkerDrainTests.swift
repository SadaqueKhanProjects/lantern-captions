import Foundation

// Run this binary as the worker too. No audio device, Python or models required.
@main
enum WorkerDrainTests {
    static func fakeWorker() {
        func emit(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
        emit(#"{"type":"ready"}"#)
        let mode = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).lastPathComponent
        if mode == "unexpected" { return }
        let audio = FileHandle.standardInput.readDataToEndOfFile()
        if mode == "failure" { exit(9) }
        if mode == "partial" { FileHandle.standardOutput.write(Data("{".utf8)); return }
        guard audio == Data("first last".utf8) else { exit(7) }
        emit(#"{"type":"caption","english":"last","chinese":"最后","pinyin":"Zuì hòu","lagMs":32}"#)
    }

    static func check(_ mode: String, expected: [String]) throws {
        let resources = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(mode, isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: resources.deletingLastPathComponent()) }
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).path
        try executable.write(to: resources.appendingPathComponent("python-path"), atomically: true, encoding: .utf8)

        let ready = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        var events: [String] = []
        let lock = NSLock()
        let worker = CaptionWorker { event in
            lock.withLock {
                switch event {
                case .ready: ready.signal()
                case .caption(let caption): events.append(caption.english)
                case .finished: events.append("finished"); done.signal()
                case .error: events.append("error"); done.signal()
                case .warning: events.append("warning")
                }
            }
        }
        try worker.start(resources: resources)
        defer { worker.stop() }
        precondition(ready.wait(timeout: .now() + 10) == .success, "Worker failed to start")
        if mode != "unexpected" {
            worker.send(Data("first ".utf8))
            worker.send(Data("last".utf8))
            worker.finish()
            worker.finish()
            worker.send(Data("ignored".utf8))
        }
        precondition(done.wait(timeout: .now() + 5) == .success, "Worker did not terminate")
        precondition(done.wait(timeout: .now() + 0.05) == .timedOut, "Duplicate terminal event")
        precondition(lock.withLock { events == expected }, "Wrong event sequence for \(mode)")
    }

    static func main() throws {
        if CommandLine.arguments.dropFirst().first == "-I" { fakeWorker(); return }
        try check("tail", expected: ["last", "finished"])
        try check("unexpected", expected: ["error"])
        try check("failure", expected: ["error"])
        try check("partial", expected: ["error"])
        print("Worker drain tests passed")
    }
}
