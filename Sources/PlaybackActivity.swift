import Foundation

/// The capture queue receives 16 kHz mono Int16 PCM. The meter and the worker
/// should react to the first sound. Extending a session needs stronger evidence.
struct PlaybackActivity {
    private static let frameSamples = 160  // 10 ms
    private static let sustainedFrames = 100
    private var frameSize = 0
    private var audibleSamples = 0
    // Remember only timestamps. The next slot is the oldest of the last
    // 100 audible frames. One second of sound must fit in three seconds.
    private var recent = [ContinuousClock.Instant?](repeating: nil, count: sustainedFrames)
    private var next = 0
    private var lastSound: ContinuousClock.Instant?

    struct Signal {
        let audible: Bool
        let sustained: Bool
        let sendTail: Bool
    }

    mutating func observe(_ pcm: Data, at now: ContinuousClock.Instant) -> Signal {
        // Also handle a paused player that stops delivering callbacks entirely.
        if let lastSound, now - lastSound > .seconds(1) {
            self = PlaybackActivity()
        }

        var audible = false
        var meaningful = false
        pcm.withUnsafeBytes { bytes in
            for sample in bytes.bindMemory(to: Int16.self) {
                // Match the quiet speech floor in audio_frames.lift_quiet_speech.
                if sample.magnitude >= 66 {
                    audible = true
                    audibleSamples += 1
                }
                frameSize += 1
                if frameSize == Self.frameSamples {
                    // A single spike can light the meter but cannot keep us alive.
                    if audibleSamples >= 3 {
                        recent[next] = now
                        next = (next + 1) % Self.sustainedFrames
                        meaningful = true
                    }
                    frameSize = 0
                    audibleSamples = 0
                }
            }
        }
        if meaningful { lastSound = now }
        // Pass the word ending and a short pause through the voice detector.
        let tail = lastSound.map { now - $0 < .milliseconds(400) } ?? false
        let sustained = meaningful && (recent[next].map { now - $0 <= .seconds(3) } ?? false)
        return Signal(audible: audible, sustained: sustained, sendTail: tail)
    }
}
