import Foundation

/// Exportable text for one session. Temporary live rewind is owned by Session.
/// The monotonic origin is independent of time-zone or clock changes during a show.
struct ReviewBuffer {
    struct Entry {
        let number: Int
        let line: HistoryLine
        var flagged = false
    }

    struct Alert: Encodable {
        let kind: String
        let atMs: Int
        var lastAtMs: Int
        var count = 1
    }

    enum End: String, Encodable {
        case stopped, inactivity, interrupted, workerEnded, workerError, finalPhraseTimeout
    }

    let wholeSession: Bool
    private let origin: ContinuousClock.Instant
    private(set) var entries: [Entry] = []
    private(set) var alerts: [Alert] = []
    private(set) var emitted = 0
    private(set) var removed = 0
    private(set) var expired = 0
    private(set) var captureDurationMs: Int?
    private(set) var end: End?

    init(wholeSession: Bool = false, origin: ContinuousClock.Instant = .now) {
        self.wholeSession = wholeSession
        self.origin = origin
    }

    func milliseconds(at time: ContinuousClock.Instant) -> Int {
        let delta = origin.duration(to: time).components
        return max(0, Int(delta.seconds * 1000 + delta.attoseconds / 1_000_000_000_000_000))
    }

    mutating func append(_ line: HistoryLine) {
        emitted += 1
        if !wholeSession { entries.removeAll(keepingCapacity: true) }
        entries.append(Entry(number: emitted, line: line))
    }

    mutating func toggleFlag(_ id: UUID) {
        guard let index = entries.lastIndex(where: { $0.line.id == id }) else { return }
        entries[index].flagged.toggle()
    }

    mutating func remove(_ id: UUID) {
        guard let index = entries.lastIndex(where: { $0.line.id == id }) else { return }
        entries.remove(at: index)
        removed += 1
    }

    mutating func expire(through cutoff: ContinuousClock.Instant) {
        let count = entries.prefix { $0.line.recorded <= cutoff }.count
        if count > 0 {
            entries.removeFirst(count)
            expired += count
        }
        if cutoff >= origin {
            let limit = milliseconds(at: cutoff)
            alerts.removeFirst(alerts.prefix { $0.lastAtMs <= limit }.count)
        }
    }

    mutating func notice(_ message: String, now: ContinuousClock.Instant = .now) {
        guard wholeSession else { return }
        // Never include arbitrary error strings, paths or system messages.
        let kind: String
        switch message {
        case "Skipped some audio to catch up with playback.": kind = "audioInputOverrun"
        case "Skipped older audio to catch up with playback.": kind = "recognitionBacklog"
        default: kind = "other"
        }
        let time = milliseconds(at: now)
        if let last = alerts.last, last.kind == kind, time - last.lastAtMs <= 1000 {
            alerts[alerts.count - 1].lastAtMs = time
            alerts[alerts.count - 1].count += 1
        } else {
            alerts.append(Alert(kind: kind, atMs: time, lastAtMs: time))
        }
    }

    mutating func stopCapture(now: ContinuousClock.Instant = .now) {
        if captureDurationMs == nil { captureDurationMs = milliseconds(at: now) }
    }

    mutating func finish(_ reason: End) {
        stopCapture()
        end = reason
    }
}
