import Foundation

/// One limit per capture. Both the main actor and the audio callback use the
/// same continuous clock, which keeps advancing while the Mac is asleep.
final class ListeningLimit {
    struct Timing {
        var interval: Duration = .seconds(60 * 60)
        var responseTime: Duration = .seconds(60)
    }

    struct Window: Equatable {
        let prompt: ContinuousClock.Instant
        let deadline: ContinuousClock.Instant
    }

    private let lock = NSLock()
    private var window: Window?

    /// Only a live, unanswered prompt may extend its own session.
    func schedule(_ timing: Timing, replacing previous: Window? = nil,
                  now: ContinuousClock.Instant = .now) -> Window? {
        lock.withLock {
            guard window == previous else { return nil }
            if let previous, !(previous.prompt..<previous.deadline).contains(now) { return nil }
            let prompt = now + timing.interval
            let next = Window(prompt: prompt, deadline: prompt + timing.responseTime)
            window = next
            return next
        }
    }

    /// A delayed timer or a late OS callback must never prolong listening.
    @discardableResult
    func forward(now: ContinuousClock.Instant = .now, _ send: () -> Void) -> Bool {
        lock.withLock {
            guard let window, now < window.deadline else { return false }
            send()
            return true
        }
    }

    func close() {
        lock.withLock { window = nil }
    }
}
