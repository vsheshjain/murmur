import AppKit

let args = CommandLine.arguments
if args.contains("--test") {
    MainActor.assumeIsolated { SelfTest.run() }
} else if let i = args.firstIndex(of: "--file"), i + 1 < args.count {
    // Murmur --file talk.wav [--lang en|hi|auto] [--words "Cliora, Relay"]
    func option(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    do {
        let engine = Engine(folder: Bundle.main.resourceURL!.appendingPathComponent("models"))
        let language = Language(rawValue: option("--lang") ?? "en") ?? .english
        let words = option("--words") ?? ""
        let audio = try Mic.load(URL(fileURLWithPath: args[i + 1]))
        let clock = ContinuousClock()
        let load = try clock.measure { try engine.warmUp(language) }
        var lang = language.rawValue, live = "", text = ""
        if language == .auto { lang = try engine.detect(audio) }
        let preview = try clock.measure {
            try engine.startLive(lang, vocabulary: words)
            for at in stride(from: 0, to: audio.count, by: 1600) {
                live = engine.pushLive(Array(audio[at..<min(at + 1600, audio.count)])) ?? live
            }
            engine.cancelLive()
        }
        let final = try clock.measure { text = try engine.transcribe(audio, lang: lang, vocabulary: words) }
        if args.contains("--tidy") {
            guard let tidy = Tidy() else { throw EngineError(message: "claude is not installed") }
            Thread.sleep(forTimeInterval: 2)   // stands in for the time spent talking
            var out: String?
            let took = clock.measure { out = tidy.run(Cleanup.run(text), TypingContext(app: option("--app") ?? "Slack"), words: words) }
            print("tidy:  \(out ?? "failed, plain text is used")\ntook \(took)")
        }
        print("lang:  \(lang)\nlive:  \(live)\nraw:   \(text)\nfinal: \(Cleanup.run(text))")
        print("audio \(Double(audio.count) / Engine.sampleRate)s, load \(load), live \(preview), final \(final)")
    } catch {
        print("error: \(error.localizedDescription)")
        exit(1)
    }
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
