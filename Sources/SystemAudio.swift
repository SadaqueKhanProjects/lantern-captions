import AVFoundation
import ScreenCaptureKit

/// The callback runs on a serial audio queue. The consumer must hand off
/// promptly to a bounded writer, never synchronously wait for the recognizer.
final class SystemAudio: NSObject {
    @MainActor private var output: AudioOutput?
    @MainActor private var stream: SCStream?

    @MainActor
    func start(onPCM: @escaping (Data) -> Void, onError: @escaping (Error) -> Void) async throws {
        guard output == nil else { throw CaptureError.busy }
        let sink = AudioOutput(onPCM: onPCM, onError: onError)
        output = sink
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard output === sink, !Task.isCancelled else { throw CancellationError() }
            guard let display = content.displays.first else { throw CaptureError.noDisplay }

            // A display anchors the system mix. Register only the audio output.
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 16_000
            config.channelCount = 1
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            config.showsCursor = false
            let capture = SCStream(filter: filter, configuration: config, delegate: sink)
            try capture.addStreamOutput(sink, type: .audio, sampleHandlerQueue: sink.queue)
            try await capture.startCapture()
            // Stop may have run while the OS was starting the stream.
            guard output === sink, !Task.isCancelled else {
                sink.invalidate()
                try? await capture.stopCapture()
                throw CancellationError()
            }
            stream = capture
        } catch {
            sink.invalidate()
            if output === sink { output = nil }
            throw error
        }
    }

    @MainActor
    func stop() async {
        output?.invalidate()
        output = nil
        let capture = stream
        stream = nil
        try? await capture?.stopCapture()
    }
}

private final class AudioOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "captions.system-audio", qos: .userInitiated)
    private let converter = PCMConverter()
    private let onPCM: (Data) -> Void
    private let onError: (Error) -> Void
    private var active = true

    init(onPCM: @escaping (Data) -> Void, onError: @escaping (Error) -> Void) {
        self.onPCM = onPCM
        self.onError = onError
    }

    func invalidate() {
        queue.sync { active = false }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard active, type == .audio, sample.isValid, sample.dataReadiness == .ready,
              sample.numSamples > 0 else { return }
        do {
            let pcm = try converter.convert(sample)
            if !pcm.isEmpty { onPCM(pcm) }
        } catch {
            fail(error)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.fail(error) }
    }

    @available(macOS 14.4, *)
    func userDidStopStream(_ stream: SCStream) {
        queue.async { self.fail(CaptureError.stopped) }
    }

    private func fail(_ error: Error) {
        guard active else { return }
        active = false
        onError(error)
    }
}

/// Keep the resampler between callbacks so that fractional frames and filter
/// state survive buffer boundaries. Rebuild it only on a format change.
final class PCMConverter {
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                       channels: 1, interleaved: true)!
    private var converter: AVAudioConverter?
    private var resetForEachBuffer = false

    func convert(_ sample: CMSampleBuffer) throws -> Data {
        guard let description = sample.formatDescription,
              var asbd = description.audioStreamBasicDescription,
              asbd.mFormatID == kAudioFormatLinearPCM, asbd.mSampleRate > 0,
              let format = AVAudioFormat(streamDescription: &asbd),
              let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples))
        else { throw CaptureError.format }
        input.frameLength = input.frameCapacity
        try sample.copyPCMData(fromRange: 0..<sample.numSamples, into: input.mutableAudioBufferList)

        if converter?.inputFormat != format {
            converter = AVAudioConverter(from: format, to: target)
            converter?.downmix = true
            resetForEachBuffer = false
        }
        let capacity = AVAudioFrameCount(ceil(Double(sample.numSamples) * target.sampleRate / format.sampleRate)) + 64
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity)
        else { throw CaptureError.format }
        if resetForEachBuffer { converter.reset() }
        func fill() throws -> AVAudioConverterOutputStatus {
            var supplied = false
            var error: NSError?
            let status = converter.convert(to: result, error: &error) { _, state in
                if supplied {
                    state.pointee = .noDataNow
                    return nil
                }
                supplied = true
                state.pointee = .haveData
                return input
            }
            if let error { throw error }
            return status
        }
        var status = try fill()
        // Some x86_64 resamplers stall after the first buffer. Retry the same
        // complete block and reset subsequent ones only on the affected stream.
        if !resetForEachBuffer, result.frameLength == 0, status == .inputRanDry,
           format.sampleRate != target.sampleRate, sample.numSamples >= 128 {
            resetForEachBuffer = true
            converter.primeMethod = .none
            converter.reset()
            status = try fill()
        }
        guard status != .error, let samples = result.int16ChannelData else { throw CaptureError.format }
        return Data(bytes: samples[0], count: Int(result.frameLength) * MemoryLayout<Int16>.size)
    }
}

private enum CaptureError: LocalizedError {
    case busy, noDisplay, format, stopped

    var errorDescription: String? {
        switch self {
        case .busy: return "System audio capture is already starting or running."
        case .noDisplay: return "Connect a display and try again."
        case .stopped: return "Audio sharing stopped in Control Center."
        case .format: return "Could not convert system audio. Check the output device and try again."
        }
    }
}
