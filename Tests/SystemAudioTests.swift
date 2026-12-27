import AVFoundation

/// Synthetic Core Media buffers only. Never opens a stream or requests access.
@main
enum SystemAudioTests {
    static func sample(rate: Double, values: [Float]) throws -> CMSampleBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(values.count))!
        let count = Int(rate / 100)
        let audio = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        audio.frameLength = audio.frameCapacity
        for (channel, value) in values.enumerated() {
            audio.floatChannelData![channel].update(repeating: value, count: count)
        }
        let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(rate)),
                                        presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        let sample = try CMSampleBuffer(dataBuffer: nil, formatDescription: format.formatDescription,
                                        numSamples: count, sampleTimings: [timing], sampleSizes: [4])
        try sample.setDataBuffer(fromAudioBufferList: audio.audioBufferList)
        return sample
    }

    static func main() throws {
        let converter = PCMConverter()
        let mono = try converter.convert(sample(rate: 16_000, values: [-0.5]))
        precondition(mono.count == 320)
        precondition(mono.prefix(2) == Data([0x00, 0xc0]), "Expected signed little-endian samples")

        // Verify the other channel remains audible, and resampling doesn't
        // repeatedly drop filter priming frames over a full second of audio.
        for rate in [48_000.0, 44_100.0] {
            let stereo = try sample(rate: rate, values: [0, 0.5])
            var speech = Data()
            for _ in 0..<100 {
                let block = try converter.convert(stereo)
                precondition(!block.isEmpty, "Resampler stalled at \(rate) Hz")
                speech.append(block)
            }
            precondition((31_800...32_000).contains(speech.count))
            let amplitude = speech.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4_000, as: Int16.self) }
            precondition(amplitude > 4_000, "Right channel was lost")
        }
        let silent = try converter.convert(sample(rate: 16_000, values: [0]))
        precondition(silent == Data(count: 320))
        print("System audio conversion passed")
    }
}
