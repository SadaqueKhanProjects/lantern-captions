import Foundation

/// One gate per capture. The UI and audio callback consult the same deadlines
/// on a continuous clock, even if the Mac sleeps or the main thread is busy.
final class ListeningLimit {
    struct Timing {
        var interval: Duration = .seconds(60 * 60)
        var responseTime: Duration = .seconds(60)
        var waitingAfter: Duration = .seconds(30)
        var standbyAfter: Duration = .seconds(5 * 60)
        var idleAfter: Duration = .seconds(10 * 60)
    }

    enum Inactivity { case listening, waiting, standby }
    enum Reason { case silence, hourly }

    struct Window: Equatable {
        let reason: Reason
        let prompt: ContinuousClock.Instant
        let deadline: ContinuousClock.Instant
    }

    struct State {
        let inactivity: Inactivity
        let checkIn: Window?
        let nextUpdate: ContinuousClock.Instant
    }

    enum Event { case none, sound, resumed }

    private let lock = NSLock()
    private let timing: Timing
    private var hourly: ContinuousClock.Instant?
    private var lastActivity = ContinuousClock.now
    private var playback = PlaybackActivity()
    private var nextMeterUpdate: ContinuousClock.Instant?

    init(timing: Timing = .init()) { self.timing = timing }

    func start(now: ContinuousClock.Instant? = nil) {
        lock.withLock {
            let now = now ?? .now
            lastActivity = now
            hourly = now + timing.interval
        }
    }

    // Call only while locked. Audio may postpone the idle prompt, never the
    // hourly confirmation. Prefer the hourly prompt when both fall together.
    private func window() -> Window? {
        guard let hourly else { return nil }
        let silence = lastActivity + timing.idleAfter
        let prompt = min(silence, hourly)
        return Window(reason: hourly <= silence ? .hourly : .silence,
                      prompt: prompt, deadline: prompt + timing.responseTime)
    }

    /// Nil means the gate is closed or expired. Even without PCM callbacks,
    /// schedule a wake at the next visible transition or the hard cutoff.
    func state(now: ContinuousClock.Instant? = nil) -> State? {
        lock.withLock {
            let now = now ?? .now
            guard let window = window(), now < window.deadline else { return nil }
            let wait = lastActivity + timing.waitingAfter
            let standby = lastActivity + timing.standbyAfter
            let inactivity: Inactivity = now >= standby ? .standby : now >= wait ? .waiting : .listening
            let checkIn = now >= window.prompt ? window : nil
            var next = checkIn == nil ? window.prompt : window.deadline
            if now < wait { next = min(next, wait) }
            if now < standby { next = min(next, standby) }
            return State(inactivity: inactivity, checkIn: checkIn, nextUpdate: next)
        }
    }

    /// Accept only a response for the prompt that is still on screen.
    @discardableResult
    func renew(_ previous: Window, now: ContinuousClock.Instant? = nil) -> Bool {
        lock.withLock {
            let now = now ?? .now
            guard window() == previous, (previous.prompt..<previous.deadline).contains(now) else { return false }
            lastActivity = now
            hourly = now + timing.interval
            playback = PlaybackActivity()
            return true
        }
    }

    /// Check the deadline before observing sound. A late callback cannot revive
    /// an expired session, even if the main thread hasn't dismissed the prompt.
    @discardableResult
    func forward(_ pcm: Data, now: ContinuousClock.Instant? = nil, send: (Data) -> Void) -> Event {
        lock.withLock {
            let now = now ?? .now
            guard let window = window(), now < window.deadline else { return .none }
            let silence = now - lastActivity
            let signal = playback.observe(pcm, at: now)
            if signal.sustained { lastActivity = now }

            // An idle pipe flushes and blocks the worker. Keep the capture open
            // and send the very first audible packet, including short replies.
            if silence < timing.standbyAfter || signal.audible || signal.sendTail {
                send(pcm)
            }
            let resumed = signal.sustained && silence >= timing.waitingAfter
            if resumed || (signal.audible && now >= (nextMeterUpdate ?? now)) {
                nextMeterUpdate = now + .milliseconds(200)
                return resumed ? .resumed : .sound
            }
            return .none
        }
    }

    func close() {
        lock.withLock { hourly = nil }
    }
}
