import Darwin
import Foundation

struct HistoryLine: Identifiable {
    let id: UUID
    let offset: Int
    let caption: Caption

    init(offset: Int, caption: Caption) {
        id = caption.id
        self.offset = max(0, offset)
        self.caption = caption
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
    // Detect edits or replacement in Finder between selection and confirmation.
    fileprivate let device: dev_t
    fileprivate let inode: ino_t
    fileprivate let modified: Int
    fileprivate let nanoseconds: Int
}

struct TranscriptStore {
    let directory: URL
    private static let header = Data("Lantern captions\n\n".utf8)
    private static let literalPrefix = "Literal: "

    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Lantern/Sessions", isDirectory: true)) {
        self.directory = directory.standardizedFileURL
    }

    // A fixed UTC stamp orders files independently of locale or time zone changes.
    private var stamp: DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd_HH-mm-ss.SSS'Z'"
        return format
    }

    private func openDirectory() throws -> Int32 {
        // Darwin exposes /tmp and /var through system aliases. Expand only
        // these known aliases, then reject symlinks in every path component.
        var path = directory.path
        if path.hasPrefix("/tmp/") || path.hasPrefix("/var/") { path = "/private" + path }
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw failure() }
        return fd
    }

    private func failure() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    // Validate the actual file descriptor, not just the directory entry. Opening
    // non-blocking also prevents a named pipe masquerading as a file from hanging.
    private func inspect(_ name: String, in folder: Int32, format: DateFormatter) throws -> (SavedSession, FileHandle) {
        let stem = String(name.prefix(24))
        guard name.utf8.count == 65, let started = format.date(from: stem),
              format.string(from: started) == stem,
              let id = UUID(uuidString: String(name.dropFirst(25).prefix(36))),
              name == "\(stem)_\(id.uuidString).txt" else { throw CocoaError(.fileReadCorruptFile) }
        let fd = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw failure() }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw failure() }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_uid == getuid(),
              try handle.read(upToCount: Self.header.count) == Self.header else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return (SavedSession(id: id, started: started, bytes: Int(info.st_size),
                             url: directory.appendingPathComponent(name),
                             device: info.st_dev, inode: info.st_ino,
                             modified: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec), handle)
    }

    func list() throws -> [SavedSession] {
        let folder: Int32
        do { folder = try openDirectory() }
        catch POSIXError.ENOENT { return [] }
        defer { close(folder) }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let format = stamp
        // Read just a short marker per candidate. Ignore unrelated files.
        return names.sorted(by: >).compactMap { name in
            (try? inspect(name, in: folder, format: format))?.0
        }
    }

    func save(id: UUID, started: Date, lines: [HistoryLine]) throws -> SavedSession? {
        guard !lines.isEmpty else { return nil }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let folder = try openDirectory()
        defer { close(folder) }
        let format = stamp
        let name = "\(format.string(from: started))_\(id.uuidString).txt"
        let tmp = ".\(UUID().uuidString).tmp"
        let fd = openat(folder, tmp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw failure() }
        defer { unlinkat(folder, tmp, 0) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var data = Self.header
        for line in lines {
            data.append(contentsOf: "[\(line.timecode)]\n".utf8)
            var fields = [line.caption.pinyin, line.caption.chinese, line.caption.english]
            if let literal = line.caption.literal, !literal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fields.append(Self.literalPrefix + literal)
            }
            for field in fields {
                let text = field.components(separatedBy: .newlines).joined(separator: " ")
                guard !text.isEmpty else { throw CocoaError(.fileWriteUnknown) }
                data.append(contentsOf: text.utf8)
                data.append(10)
            }
            data.append(10)
        }
        try file.write(contentsOf: data)
        try file.close()
        // Publish the complete file in one step, refusing any name collision.
        guard renameatx_np(folder, tmp, folder, name, UInt32(RENAME_EXCL)) == 0 else { throw failure() }
        return try inspect(name, in: folder, format: format).0
    }

    private func checkedFile(_ session: SavedSession, in folder: Int32) throws -> FileHandle {
        let (actual, handle) = try inspect(session.url.lastPathComponent, in: folder, format: stamp)
        guard actual == session else { throw CocoaError(.fileReadCorruptFile) }
        return handle
    }

    func read(_ session: SavedSession) throws -> [HistoryLine] {
        let folder = try openDirectory()
        defer { close(folder) }
        let file = try checkedFile(session, in: folder)
        let invalid = CocoaError(.fileReadCorruptFile)
        guard let data = try file.readToEnd(), let body = String(data: data, encoding: .utf8) else { throw invalid }
        // Each block keeps its three original lines, optionally followed by a
        // labelled explanation. The empty separator is required in both cases.
        var rows = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)[...]
        guard rows.count >= 6, rows.removeLast().isEmpty else { throw invalid }
        var lines: [HistoryLine] = []
        while !rows.isEmpty {
            guard let stamp = rows.popFirst(), let pinyin = rows.popFirst(), !pinyin.isEmpty,
                  let chinese = rows.popFirst(), !chinese.isEmpty,
                  let english = rows.popFirst(), !english.isEmpty else { throw invalid }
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
            let line = HistoryLine(offset: h * 3600 + m * 60 + s, caption: caption)
            guard stamp == "[\(line.timecode)]" else { throw invalid }
            lines.append(line)
        }
        return lines
    }

    func delete(_ session: SavedSession) throws {
        let folder = try openDirectory()
        defer { close(folder) }
        _ = try checkedFile(session, in: folder)
        guard unlinkat(folder, session.url.lastPathComponent, 0) == 0 else { throw failure() }
    }
}

extension HistoryLine {
    func matches(_ term: String) -> Bool {
        [caption.english, caption.chinese, caption.pinyin, caption.literal].contains {
            $0?.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }
}
