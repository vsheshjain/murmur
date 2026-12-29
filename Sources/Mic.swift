import AVFoundation

/// Turns buffers in the microphone's own format into 16 kHz mono, one after another.
final class Resampler {
    private let mono: AVAudioFormat, to: AVAudioFormat, converter: AVAudioConverter

    init?(from: AVAudioFormat) {
        guard let mono = AVAudioFormat(standardFormatWithSampleRate: from.sampleRate, channels: 1),
              let to = AVAudioFormat(standardFormatWithSampleRate: Engine.sampleRate, channels: 1),
              let converter = AVAudioConverter(from: mono, to: to) else { return nil }
        (self.mono, self.to, self.converter) = (mono, to, converter)
    }

    func run(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let n = Int(buffer.frameLength), channels = Int(buffer.format.channelCount)
        guard n > 0, let from = buffer.floatChannelData,
              let mix = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
              let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(n) * to.sampleRate / mono.sampleRate) + 64)
        else { return [] }
        // Mixed by hand: the converter keeps only the first of two channels, and gives silence for three or more.
        mix.frameLength = buffer.frameLength
        let m = mix.floatChannelData![0]
        for i in 0..<n {
            var sum: Float = 0
            for c in 0..<channels { sum += from[c][i * buffer.stride] }
            m[i] = sum / Float(channels)
        }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : mix
        }
        return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
    }
}

/// Records the default microphone as 16 kHz mono. The mic is only open while recording.
final class Mic {
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    /// `restarts`: how many times to carry on when the device changes, such as headphones that connect or switch mode.
    func start(restarts: Int = 3, _ onAudio: @escaping ([Float]) -> Void) throws {
        stop()
        let engine = AVAudioEngine()   // fresh each time, so a changed input device is picked up
        let input = engine.inputNode
        let from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, from.channelCount > 0 else { throw EngineError(message: "No microphone found") }
        guard let resampler = Resampler(from: from) else { throw EngineError(message: "This microphone's format is not supported") }
        input.installTap(onBus: 0, bufferSize: 2048, format: from) { buffer, _ in
            let samples = resampler.run(buffer)
            if !samples.isEmpty { onAudio(samples) }
        }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
        self.engine = engine
        // The engine stops itself on such a change. It must not be released inside the notification, so hop to main.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self, weak engine] _ in
            DispatchQueue.main.async {
                guard let self, let engine, self.engine === engine, !engine.isRunning, restarts > 0 else { return }
                try? self.start(restarts: restarts - 1, onAudio)
            }
        }
    }

    func stop() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        // Core Audio's own thread can still be starting or stopping. Letting go of the engine at once crashed Murmur
        // after quick taps on the talk key, so keep it a little longer.
        if let old = engine { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withExtendedLifetime(old) {} } }
        engine = nil
    }

    /// Reads any audio file the same way, for `--file`.
    static func load(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard let all = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              let resampler = Resampler(from: file.processingFormat) else { throw EngineError(message: "Could not read that audio file") }
        try file.read(into: all)
        return resampler.run(all)
    }
}
