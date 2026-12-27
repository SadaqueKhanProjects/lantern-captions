import Darwin
import Foundation

struct HistoryLine: Identifiable {
    let id: UUID
    let offset: Int
    let caption: Caption
    let timestamp: Date
    let recorded: ContinuousClock.Instant

    init(offset: Int = 0, caption: Caption, timestamp: Date = Date(), recorded: ContinuousClock.Instant = .now) {
        id = caption.id
        self.offset = max(0, offset)
        self.caption = caption
        self.timestamp = timestamp
        self.recorded = recorded
    }

    var timecode: String {
        String(format: "%02ld:%02ld:%02ld", offset / 3600, offset / 60 % 60, offset % 60)
    }
}

struct SavedSession: Identifiable, Equatable {
    let id: UUID
    let started: Date
    let bytes: Int
    let url: URL
    // Detect edits or replacement between discovery and removal.
    fileprivate let device: dev_t
    fileprivate let inode: ino_t
    fileprivate let modified: Int
    fileprivate let nanoseconds: Int
    fileprivate let changed: Int
    fileprivate let changedNanoseconds: Int
}

struct TranscriptStore {
    let directory: URL
    static let header = Data("Lantern captions\n\n".utf8)
    static let literalPrefix = "Literal: "

    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Lantern/Sessions", isDirectory: true)) {
        self.directory = directory.standardizedFileURL
    }

    // A fixed UTC stamp orders files independently of locale or time zone changes.
    var stamp: DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd_HH-mm-ss.SSS'Z'"
        return format
    }

    func openDirectory() throws -> Int32 {
        // Darwin exposes /tmp and /var through system aliases. Expand only
        // these known aliases, then reject symlinks in every path component.
        var path = directory.path
        if path.hasPrefix("/tmp/") || path.hasPrefix("/var/") { path = "/private" + path }
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw failure() }
        return fd
    }

    func failure() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    // Validate the actual file descriptor, not just the directory entry. Opening
    // non-blocking also prevents a named pipe masquerading as a file from hanging.
    private func inspect(_ name: String, in folder: Int32, format: DateFormatter) throws -> (SavedSession, FileHandle)? {
        let stem = String(name.prefix(24))
        guard name.utf8.count == 65, let started = format.date(from: stem),
              format.string(from: started) == stem,
              let id = UUID(uuidString: String(name.dropFirst(25).prefix(36))),
              name == "\(stem)_\(id.uuidString).txt" else { return nil }
        let fd = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw failure() }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw failure() }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_uid == getuid() else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard try handle.read(upToCount: Self.header.count) == Self.header else { return nil }
        guard info.st_mode & 0o7777 == 0o600 else { throw CocoaError(.fileReadCorruptFile) }
        return (SavedSession(id: id, started: started, bytes: Int(info.st_size),
                             url: directory.appendingPathComponent(name),
                             device: info.st_dev, inode: info.st_ino,
                             modified: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec,
                             changed: info.st_ctimespec.tv_sec, changedNanoseconds: info.st_ctimespec.tv_nsec), handle)
    }

    func list() throws -> [SavedSession] {
        try scan().items
    }

    private func scan() throws -> (items: [SavedSession], failed: Bool) {
        let folder: Int32
        do { folder = try openDirectory() }
        catch POSIXError.ENOENT { return ([], false) }
        defer { close(folder) }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let format = stamp
        // Read just a short marker per candidate. Ignore unrelated files.
        var failed = false
        var items: [SavedSession] = []
        for name in names.sorted(by: >) {
            do {
                if let (item, _) = try inspect(name, in: folder, format: format) { items.append(item) }
            } catch { failed = true }
        }
        return (items, failed)
    }

    private func checkedFile(_ session: SavedSession, in folder: Int32) throws -> FileHandle {
        guard let (actual, handle) = try inspect(session.url.lastPathComponent, in: folder, format: stamp),
              actual == session else { throw CocoaError(.fileReadCorruptFile) }
        return handle
    }

    func read(_ session: SavedSession) throws -> [HistoryLine] {
        let folder = try openDirectory()
        defer { close(folder) }
        let file = try checkedFile(session, in: folder)
        let invalid = CocoaError(.fileReadCorruptFile)
        guard let data = try file.readToEnd(), data.count == session.bytes - Self.header.count,
              let body = String(data: data, encoding: .utf8),
              body.unicodeScalars.allSatisfy({ $0 == "\n" || !Self.invalidCharacters.contains($0) })
        else { throw invalid }
        // Each block keeps its three original lines, optionally followed by a
        // labelled explanation. The empty separator is required in both cases.
        var rows = body.split(separator: "\n", omittingEmptySubsequences: false)[...]
        guard rows.count >= 6, rows.removeLast().isEmpty else { throw invalid }
        var lines: [HistoryLine] = []
        while !rows.isEmpty {
            guard let stamp = rows.popFirst(), let pinyin = rows.popFirst(),
                  let chinese = rows.popFirst(), let english = rows.popFirst(),
                  [pinyin, chinese, english].allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty })
            else { throw invalid }
            let clock = stamp.dropFirst().dropLast().split(separator: ":")
            guard clock.count == 3, let h = Int(clock[0]), (0..<(Int.max / 3600)).contains(h),
                  let m = Int(clock[1]), (0..<60).contains(m), let s = Int(clock[2]), (0..<60).contains(s) else {
                throw invalid
            }
            var literal: String?
            if let extra = rows.first, extra.hasPrefix(Self.literalPrefix) {
                let text = String(rows.removeFirst().dropFirst(Self.literalPrefix.count))
                guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { throw invalid }
                literal = text
            }
            guard rows.popFirst()?.isEmpty == true else { throw invalid }
            let caption = Caption(english: String(english), chinese: String(chinese),
                                  pinyin: String(pinyin), lagMs: 0, literal: literal)
            let offset = h * 3600 + m * 60 + s
            let line = HistoryLine(offset: offset, caption: caption,
                                   timestamp: session.started.addingTimeInterval(Double(offset)))
            guard stamp == "[\(line.timecode)]", line.offset >= (lines.last?.offset ?? 0) else { throw invalid }
            lines.append(line)
        }
        return lines
    }

    private static let invalidCharacters = CharacterSet.controlCharacters.union(.newlines)

    func delete(_ session: SavedSession) throws {
        _ = try read(session)
        try removeVerified(session)
    }

    private func removeVerified(_ session: SavedSession) throws {
        let folder = try openDirectory()
        defer { close(folder) }
        _ = try checkedFile(session, in: folder)
        guard unlinkat(folder, session.url.lastPathComponent, 0) == 0 else { throw failure() }
    }

    /// Read only the private files written by older versions. Even an expired
    /// session must pass all validation before its original file can be removed.
    func migrateLegacy(now: Date, lifetime: TimeInterval)
        -> (sessions: [(id: UUID, started: Date, lines: [HistoryLine])], failed: Bool) {
        let instant = ContinuousClock.now
        guard lifetime.isFinite, lifetime > 0, now.timeIntervalSince1970.isFinite,
              let scan = try? scan() else { return ([], true) }
        var failed = scan.failed
        var sessions: [(UUID, Date, [HistoryLine])] = []
        for item in scan.items {
            do {
                let lines = try read(item)
                let elapsed = now.timeIntervalSince(item.started)
                // An entirely future-dated file might belong to a machine with
                // an incorrect clock. Leave it untouched for a later attempt.
                guard let first = lines.first, Double(first.offset) <= elapsed else {
                    failed = true
                    continue
                }
                let recent = lines.compactMap { line -> HistoryLine? in
                    let age = now.timeIntervalSince(line.timestamp)
                    guard age < lifetime, age >= -60 else { return nil }
                    // A small clock correction must never extend retention.
                    return HistoryLine(offset: age < 0 ? Int(elapsed) : line.offset, caption: line.caption,
                                       timestamp: min(line.timestamp, now), recorded: instant - .seconds(max(0, age)))
                }
                try removeVerified(item)
                if !recent.isEmpty { sessions.append((item.id, item.started, recent)) }
            } catch { failed = true }
        }
        return (sessions, failed)
    }
}

extension HistoryLine {
    func matches(_ term: String) -> Bool {
        [caption.english, caption.chinese, caption.pinyin, caption.literal].contains {
            $0?.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
