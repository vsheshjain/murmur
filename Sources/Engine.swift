import Foundation

/// Which recognizer to use. TinyASR takes exactly one language per recording.
enum Language: String, CaseIterable {
    case english = "en", hindi = "hi", auto = "auto"
    var title: String {
        switch self {
        case .english: "English"
        case .hindi: "Hindi"
        case .auto: "Detect English or Hindi"
        }
    }
}

struct EngineError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private struct Word: Decodable { let text: String; let join: Bool? }
private struct Event: Decodable { let type: String; let words: [Word]?; let open: [Word]?; let tail: [Word]? }

/// Runs TinyASR. Every call happens on `queue`: the C objects are not thread-safe.
final class Engine: @unchecked Sendable {
    static let sampleRate = 16_000.0
    let queue = DispatchQueue(label: "murmur.engine", qos: .userInteractive)

    private let folder: URL
    private var packs: [String: OpaquePointer] = [:]
    private var detector: OpaquePointer?
    private var session: OpaquePointer?
    private var committed = ""
    /// How hard to listen for your words. TinyASR's 1.5 rarely finds a made-up name; at 3 and over, similar words turn into it.
    private static let wordScore: Float = 2.5

    init(folder: URL) { self.folder = folder }

    private static let threads: UInt32 = {
        var n: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.perflevel0.physicalcpu", &n, &size, nil, 0) == 0 && n > 0 ? UInt32(n) : 2
    }()

    private func path(_ name: String) -> String { folder.appendingPathComponent(name).path }

    /// Loads a language's model once and keeps it (about 100 MB of memory each).
    private func pack(_ lang: String) throws -> OpaquePointer {
        let file = lang == "hi" ? "hi-mr-ur.tzf" : "en-es-it-pt.tzf"
        if let p = packs[file] { return p }
        var err = [CChar](repeating: 0, count: 512)
        guard let m = tinyasr_load_file(path(file), path("silero_vad.onnx"), &err, err.count) else {
            throw EngineError(message: "Could not load \(file): \(String(cString: err))")
        }
        tinyasr_set_threads(m, Self.threads)
        if tinyasr_set_para_file(m, path("tinypar.tpar"), &err, err.count) != 1 {
            NSLog("Murmur: no paragraph model: %@", String(cString: err))
        }
        packs[file] = m
        return m
    }

    func warmUp(_ language: Language) throws {
        if language != .hindi { _ = try pack("en") }
        if language != .english { _ = try pack("hi") }
        if language == .auto { try loadDetector() }
    }

    private func loadDetector() throws {
        guard detector == nil else { return }
        let model = try Data(contentsOf: folder.appendingPathComponent("tinylid.bin"))
        let vad = try Data(contentsOf: folder.appendingPathComponent("silero_vad.onnx"))
        detector = model.withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, model.count) }
        guard let detector else { throw EngineError(message: "Could not load the language detector") }
        _ = vad.withUnsafeBytes { tinylid_set_vad(detector, $0.bindMemory(to: UInt8.self).baseAddress, vad.count) }
        tinylid_set_threads(detector, Self.threads)
    }

    func detect(_ audio: [Float]) throws -> String {
        try loadDetector()
        var out = [CChar](repeating: 0, count: 32)
        return tinylid_detect(detector, audio, audio.count, "en,hi", &out, out.count, nil) == 1 ? String(cString: out) : "en"
    }

    // MARK: live preview

    func startLive(_ lang: String, vocabulary: String) throws {
        cancelLive()
        var err = [CChar](repeating: 0, count: 512)
        guard let s = tinyasr_session_new(try pack(lang), lang, nil, 1, 0, &err, err.count) else {
            throw EngineError(message: String(cString: err))
        }
        if !vocabulary.isEmpty { tinyasr_session_set_context(s, vocabulary, nil, nil, Self.wordScore) }
        session = s
        committed = ""
    }

    /// Feeds audio and returns the text so far, or nil if nothing changed.
    func pushLive(_ audio: [Float]) -> String? {
        guard let session, let json = tinyasr_session_push(session, audio, audio.count) else { return nil }
        guard let events = try? JSONDecoder().decode([Event].self, from: Data(String(cString: json).utf8)), !events.isEmpty else { return nil }
        var partial = ""
        for e in events {
            switch e.type {
            case "commit": committed = Self.join(e.words ?? [], after: committed); partial = ""
            case "replace": committed = Self.join(e.words ?? [], after: ""); partial = ""
            case "partial": partial = Self.join((e.open ?? []) + (e.tail ?? []), after: "")
            default: break
            }
        }
        return partial.isEmpty ? committed : committed.isEmpty ? partial : committed + " " + partial
    }

    func cancelLive() {
        tinyasr_session_free(session)
        session = nil
    }

    // MARK: final text

    /// The accurate full-context pass over the whole recording.
    func transcribe(_ audio: [Float], lang: String, vocabulary: String) throws -> String {
        var err = [CChar](repeating: 0, count: 512)
        guard let f = tinyasr_file_new(try pack(lang), lang, 0, &err, err.count) else {
            throw EngineError(message: String(cString: err))
        }
        defer { tinyasr_file_free(f) }
        if !vocabulary.isEmpty { tinyasr_file_set_context(f, vocabulary, nil, nil, Self.wordScore) }
        var text = ""
        func drain() throws {
            while let json = tinyasr_file_next(f) {
                text = Self.join(try JSONDecoder().decode([Word].self, from: Data(String(cString: json).utf8)), after: text)
            }
        }
        let step = Int(Self.sampleRate) * 10
        for at in stride(from: 0, to: audio.count, by: step) {
            let part = Array(audio[at..<min(at + step, audio.count)])
            tinyasr_file_push(f, part, part.count)
            try drain()
        }
        // A little silence, so the last sentence counts as finished.
        let silence = [Float](repeating: 0, count: Int(Self.sampleRate * 0.5))
        tinyasr_file_push(f, silence, silence.count)
        tinyasr_file_finish(f)
        try drain()
        // Your words can, rarely, leave nothing at all. Then listen again without them.
        return text.isEmpty && !vocabulary.isEmpty ? try transcribe(audio, lang: lang, vocabulary: "") : text
    }

    /// `join` words go straight on; the paragraph model sends line breaks as such words.
    private static func join(_ words: [Word], after start: String) -> String {
        words.reduce(into: start) { out, w in
            if !(w.join ?? false), !out.isEmpty, out.last?.isNewline == false { out += " " }
            out += w.text
        }
    }
}
