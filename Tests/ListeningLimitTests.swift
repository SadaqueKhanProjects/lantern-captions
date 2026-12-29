import Foundation

@main
enum ListeningLimitTests {
    static let start = ContinuousClock.now
    static func time(_ seconds: Int) -> ContinuousClock.Instant { start + .seconds(seconds) }
    static let quiet = Data(repeating: 0, count: 320)
    static let sound = Data(repeating: 1, count: 320)  // 10 ms of PCM above the activity floor

    static func main() {
        checkSilence()
        checkRepeatedSounds()
        checkWake()
        checkOverlap()
        checkHourly()
        print("Silence, standby, short sounds, wake, hourly overlap and hard deadlines passed")
    }

    static func checkSilence() {
        let gate = ListeningLimit()
        gate.forward(sound, now: start) { _ in preconditionFailure() }
        gate.start(now: start)
        precondition(gate.state(now: start)?.nextUpdate == time(30))
        precondition(gate.state(now: time(29))?.inactivity == .listening)
        precondition(gate.state(now: time(30))?.inactivity == .waiting)
        precondition(gate.state(now: time(30))?.nextUpdate == time(300))
        var packets = 0
        gate.forward(quiet, now: time(299)) { _ in packets += 1 }
        precondition(packets == 1)
        precondition(gate.state(now: time(300))?.inactivity == .standby)
        precondition(gate.state(now: time(300))?.nextUpdate == time(600))
        // A paused player may send zeros, background noise or no callbacks.
        let noise = [Int16](repeating: 12, count: 160).withUnsafeBytes { Data($0) }
        for second in 300..<600 {
            gate.forward(noise, now: time(second)) { _ in packets += 1 }
        }
        precondition(packets == 1)
        precondition(gate.state(now: time(599))?.checkIn == nil)
        let prompt = gate.state(now: time(600))!.checkIn!
        precondition(prompt.reason == .silence && prompt.deadline == time(660))
        precondition(gate.state(now: time(659))?.nextUpdate == time(660))
        // Sleeping past the deadline must block even the very first loud packet.
        gate.forward(Data(repeating: 1, count: 32000), now: time(660)) { _ in preconditionFailure() }
        precondition(gate.state(now: time(660)) == nil)
        precondition(!gate.renew(prompt, now: time(660)))
        gate.forward(sound, now: time(5000)) { _ in preconditionFailure() }
    }

    static func checkRepeatedSounds() {
        let gate = ListeningLimit()
        gate.start(now: start)
        gate.forward(Data(repeating: 1, count: 32000), now: time(1)) { _ in }
        // A repeating chirp after a show stops must not keep the preceding
        // speech active indefinitely, even with gaps below one second.
        for tick in 1...700 {
            gate.forward(sound, now: time(1) + .milliseconds(tick * 900)) { _ in }
        }
        precondition(gate.state(now: time(631))?.checkIn?.reason == .silence)
        var detector = PlaybackActivity()
        var spike = quiet
        spike[1] = 1
        for tick in 0..<200 {
            let signal = detector.observe(spike, at: start + .milliseconds(tick * 10))
            precondition(signal.audible && !signal.sustained)
        }
    }

    static func checkWake() {
        let gate = ListeningLimit()
        gate.start(now: start)
        var sent: [Data] = []
        let ping = Data(repeating: 1, count: 19200)  // 600 ms, short enough to ignore
        gate.forward(ping, now: time(310)) { sent.append($0) }
        gate.forward(quiet, now: time(310) + .milliseconds(250)) { sent.append($0) }
        gate.forward(quiet, now: time(311)) { sent.append($0) }
        precondition(sent == [ping, quiet])
        // Another isolated chime much later must not add to the first.
        gate.forward(ping, now: time(599)) { _ in }
        let prompt = gate.state(now: time(600))!.checkIn!
        gate.forward(ping, now: time(605)) { _ in }
        precondition(gate.state(now: time(606))?.checkIn == prompt)
        // Simulate real 10 ms callbacks. Never drop the first syllable on wake.
        var forwarded = 0
        var resumes = 0
        for i in 0..<150 {
            let event = gate.forward(sound, now: time(610) + .milliseconds(10 * i)) { _ in forwarded += 1 }
            if event == .resumed { resumes += 1 }
        }
        precondition(forwarded == 150 && resumes == 1)
        precondition(!gate.renew(prompt, now: time(612)))
        let state = gate.state(now: time(612))!
        precondition(state.inactivity == .listening && state.checkIn == nil)
        precondition(state.nextUpdate == time(641) + .milliseconds(490))
        precondition(gate.state(now: time(660))?.inactivity == .waiting)
        let renewed = gate.state(now: time(1212))!.checkIn!
        precondition(gate.renew(renewed, now: time(1220)))
        precondition(gate.state(now: time(1220))?.nextUpdate == time(1250))
        precondition(gate.state(now: time(1820))?.checkIn?.reason == .silence)
    }

    static func checkOverlap() {
        // A silence check can start just before the hourly prompt. Sound can
        // cancel only the first. The hourly deadline never moves on its own.
        let gate = ListeningLimit(timing: .init(interval: .seconds(620)))
        gate.start(now: start)
        let idle = gate.state(now: time(600))!.checkIn!
        precondition(idle.reason == .silence)
        gate.forward(Data(repeating: 1, count: 32000), now: time(630)) { _ in }
        let hourly = gate.state(now: time(630))!.checkIn!
        precondition(hourly.reason == .hourly && hourly.deadline == time(680))
        precondition(!gate.renew(idle, now: time(631)))
        gate.forward(Data(repeating: 1, count: 32000), now: time(680)) { _ in preconditionFailure() }
    }

    static func checkHourly() {
        let gate = ListeningLimit()
        gate.start(now: start)
        for second in stride(from: 500, through: 3500, by: 500) {
            gate.forward(Data(repeating: 1, count: 32000), now: time(second)) { _ in }
        }
        let first = gate.state(now: time(3600))!.checkIn!
        precondition(first.reason == .hourly && first.prompt == time(3600))
        precondition(first.deadline == time(3660))
        gate.forward(Data(repeating: 1, count: 32000), now: time(3610)) { _ in }
        precondition(gate.state(now: time(3610))?.checkIn == first)
        precondition(!gate.renew(first, now: time(3599)))
        precondition(gate.renew(first, now: time(3630)))
        precondition(!gate.renew(first, now: time(3631)))
        for second in stride(from: 4100, through: 7100, by: 500) {
            gate.forward(Data(repeating: 1, count: 32000), now: time(second)) { _ in }
        }
        let next = gate.state(now: time(7230))!.checkIn!
        precondition(next.reason == .hourly && next.prompt == time(7230))
        precondition(!gate.renew(next, now: next.deadline))
        gate.forward(sound, now: next.deadline) { _ in preconditionFailure() }
        gate.close()
        gate.forward(sound, now: start) { _ in preconditionFailure() }
    }
}
