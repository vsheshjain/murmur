import AppKit
import AVFoundation
import ServiceManagement

@MainActor final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let engine = Engine(folder: Bundle.main.resourceURL!.appendingPathComponent("models"))
    private let mic = Mic()
    private let hud = HUD()
    private let hotkey = Hotkey(key: TalkKey(rawValue: UserDefaults.standard.string(forKey: "key") ?? "") ?? .fn)
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var language = Language(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .english
    private var audio: [Float] = []
    private var recording = 0          // the current recording's number; 0 when idle
    private var count = 0
    private var history: [String] = [] // kept in memory only
    private var trusted = false
    private var tidyOn = UserDefaults.standard.bool(forKey: "tidy")
    private var tidy: Tidy?
    private var namesOn = UserDefaults.standard.object(forKey: "names") as? Bool ?? true
    private var names: TermsReader?
    private var tagOn = UserDefaults.standard.object(forKey: "tag") as? Bool ?? false
    private var released = ContinuousClock.now   // when the talk key was let go
    private let outbox = DispatchQueue(label: "murmur.outbox", qos: .userInitiated)   // one at a time, so texts paste in the order you said them
    private var waiting = 0            // recordings being turned into text
    private static let limit = 10 * 60 // seconds

    private static let wordsFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Murmur/words.txt")

    func applicationDidFinishLaunching(_ note: Notification) {
        icon("waveform")
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu

        hotkey.onStart = { [weak self] in self?.start() }
        hotkey.onStop = { [weak self] in self?.stop() }
        hotkey.onCancel = { [weak self] in self?.cancel() }
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        hotkey.listen()
        askForFn()
        if !trusted { waitForTrust() }
        Log.add("started, key: \(hotkey.key.rawValue), access: \(trusted)")
        warmUp()
    }

    func applicationWillTerminate(_ note: Notification) {
        cancel()
        Paste.restore()
    }

    /// Fn needs Input Monitoring when another dictation app uses it too.
    private func askForFn() {
        guard hotkey.key == .fn, !CGPreflightListenEventAccess() else { return }
        Log.add("asking for Input Monitoring")
        CGRequestListenEventAccess()
    }

    private func waitForTrust() {
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { timer in
            guard AXIsProcessTrusted() else { return }
            timer.invalidate()
            MainActor.assumeIsolated {
                self.trusted = true
                self.hotkey.listen()
                self.hud.show(.message, "Ready. Hold \(self.hotkey.key.title) and talk.")
            }
        }
    }

    private func warmUp() {
        let language = language
        engine.queue.async { [engine] in
            do { try engine.warmUp(language) } catch { DispatchQueue.main.async { self.hud.show(.message, error.localizedDescription) } }
        }
    }

    private func icon(_ name: String) {
        status.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Murmur")
    }

    private var vocabulary: String {
        ((try? String(contentsOf: Self.wordsFile, encoding: .utf8)) ?? "")
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }.joined(separator: ", ")
    }

    // MARK: recording

    private func start() {
        if recording != 0 { finish(recording) }   // pressed again in the short moment `stop` waits
        let allowed = AVCaptureDevice.authorizationStatus(for: .audio)
        guard allowed == .authorized else {
            hotkey.reset()
            if allowed == .notDetermined { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
            return hud.show(.message, allowed == .notDetermined ? "Allow the microphone, then try again."
                : "Allow Murmur in System Settings, Privacy, Microphone.")
        }
        count += 1
        let id = count
        recording = id
        audio = []
        do {
            try mic.start { [weak self] samples in
                let rms = sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count))
                let level = min(1, max(0, (20 * log10(max(rms, 1e-6)) + 55) / 40))
                DispatchQueue.main.async { self?.heard(samples, level, id) }
            }
        } catch {
            recording = 0
            hotkey.reset()
            return hud.show(.message, error.localizedDescription)
        }
        icon("waveform.circle.fill")
        Log.add("recording")
        hud.show(.listening)
        if tidyOn { tidy = Tidy() }
        if namesOn, language != .hindi, AXIsProcessTrusted() { names = TermsReader(NSWorkspace.shared.frontmostApplication, own: vocabulary.components(separatedBy: ", ")) }
    }

    private func heard(_ samples: [Float], _ level: Float, _ id: Int) {
        guard recording == id else { return }
        audio += samples
        hotkey.checkHeld(hotkey.isHeld, at: ProcessInfo.processInfo.systemUptime)
        hud.model.push(level)
        if audio.count > Self.limit * Int(Engine.sampleRate) { hotkey.reset(); stop() }
    }

    private func cancel() {
        guard recording != 0 else { return }
        recording = 0
        mic.stop()
        audio = []
        tidy = nil
        names = nil
        icon("waveform")
        hud.hide()
    }

    private func stop() {
        guard recording != 0 else { return }
        let id = recording
        released = .now
        // Keep the mic open for a moment so the last word is not cut off.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.finish(id) }
    }

    private func finish(_ id: Int) {
        guard recording == id else { return }
        recording = 0
        mic.stop()
        icon("waveform")
        hud.show(.working)
        let audio = audio, language = language, words = vocabulary, tidy = tidy, names = names, released = released
        let front = tidy == nil ? nil : NSWorkspace.shared.frontmostApplication
        waiting += 1
        self.audio = []
        self.tidy = nil
        self.names = nil
        engine.queue.async { [engine, outbox] in
            let result = Result {
                let lang = language == .auto ? try engine.detect(audio) : language.rawValue
                return Cleanup.run(try engine.transcribe(audio, lang: lang, vocabulary: words))
            }
            // Off the engine's queue, so the next recording is not held up.
            outbox.async {
                let tidied = result.map { heard in
                    let (text, used) = names?.get()?.fix(heard) ?? (heard, [])
                    if !used.isEmpty { Log.add("terms put in: \(used.count)"); Learned.add(used) }
                    if let list = Cleanup.list(text) { return list }
                    guard Cleanup.needsTidy(text), let tidy, let context = TypingContext.read(front) else { return text }
                    // Claude gets only the terms that are in the text, so it keeps their spelling.
                    return tidy.run(text, context, words: ([words] + used).filter { !$0.isEmpty }.joined(separator: ", ")) ?? text
                }
                DispatchQueue.main.async { self.deliver(tidied, released) }
            }
        }
    }

    private func deliver(_ result: Result<String, Error>, _ released: ContinuousClock.Instant) {
        waiting -= 1
        let free = recording == 0 && waiting == 0   // otherwise the HUD belongs to a newer recording
        if free { hud.hide() }
        switch result {
        case .failure(let error): Log.add("failed: \(error.localizedDescription)"); if free { hud.show(.message, error.localizedDescription) }
        case .success(let text) where text.isEmpty: Log.add("no words heard"); if free { hud.show(.message, "I didn't hear any words.") }
        case .success(let text):
            history.insert(text, at: 0)
            history = Array(history.prefix(10))
            let took = (ContinuousClock.now - released) / .seconds(1)
            let tag = tagOn ? String(format: "[M %.1fs] ", took) : ""
            Log.add(String(format: "text ready after %.2f s, %d characters", took, text.count))
            if AXIsProcessTrusted() {
                let outcome = Paste.deliver(tag + text)
                Log.add("delivered: \(outcome)")
                if outcome == .notAllowed, free {
                    let name = NSWorkspace.shared.frontmostApplication?.localizedName ?? "this app"
                    hud.show(.message, "Copied: press Command-V. To paste for you, Murmur needs access to \(name).")
                }
            } else {
                Paste.copy(text)
                if free { hud.show(.message, "Copied. Allow Accessibility so I can paste it for you.") }
            }
        }
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if AXIsProcessTrusted() {
            menu.addItem(withTitle: "Hold \(hotkey.key.title) to talk, or tap it twice for hands-free", action: nil, keyEquivalent: "")
        } else {
            add(menu, "Allow Accessibility to start…", #selector(openAccessibility))
        }
        menu.addItem(.separator())
        submenu(menu, "Language", Language.allCases.map { ($0.title, $0.rawValue, $0 == language) }, #selector(pickLanguage))
        submenu(menu, "Talk key", TalkKey.allCases.map { ($0.title, $0.rawValue, $0 == hotkey.key) }, #selector(pickKey))
        add(menu, "My words…", #selector(editWords))
        if Tidy.program != nil {
            let item = add(menu, "Tidy with Claude (sends text online)", #selector(toggleTidy))
            item.state = tidyOn ? .on : .off
            item.toolTip = "Sends the words, the app and window name, and up to 400 characters before your cursor to Claude. Never audio."
        }
        add(menu, Tidy.program == nil ? "Set up Claude…" : "Check or sign in to Claude…", #selector(setUpClaude))
        let names = add(menu, "Use words on my screen", #selector(toggleNames))
        names.state = namesOn ? .on : .off
        names.toolTip = "While you talk, reads the text in the window you are in, to spell names and special terms right. It stays on this Mac."
        if FileManager.default.fileExists(atPath: Learned.file.path) { add(menu, "Learned words…", #selector(openLearned)) }
        add(menu, "Tag my text with the time it took", #selector(toggleTag)).state = tagOn ? .on : .off
        if !history.isEmpty {
            submenu(menu, "Copy a recent one", history.map { (String($0.prefix(60)), $0, false) }, #selector(copyRecent))
        }
        menu.addItem(.separator())
        add(menu, "Open at login", #selector(toggleLogin)).state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "Quit Murmur", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    @discardableResult private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ value: String? = nil) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        return item
    }

    private func submenu(_ menu: NSMenu, _ title: String, _ items: [(String, String, Bool)], _ action: Selector) {
        let sub = NSMenu()
        for (name, value, on) in items { add(sub, name, action, value).state = on ? .on : .off }
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = sub
    }

    @objc private func pickLanguage(_ item: NSMenuItem) {
        guard let l = Language(rawValue: item.representedObject as? String ?? "") else { return }
        language = l
        UserDefaults.standard.set(l.rawValue, forKey: "language")
        warmUp()
    }

    @objc private func pickKey(_ item: NSMenuItem) {
        guard let k = TalkKey(rawValue: item.representedObject as? String ?? "") else { return }
        cancel()
        hotkey.reset()
        hotkey.key = k
        UserDefaults.standard.set(k.rawValue, forKey: "key")
        askForFn()
    }

    @objc private func copyRecent(_ item: NSMenuItem) { Paste.copy(item.representedObject as? String ?? "") }

    @objc private func editWords() {
        if !FileManager.default.fileExists(atPath: Self.wordsFile.path) {
            try? FileManager.default.createDirectory(at: Self.wordsFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "# Names and words Murmur should listen for, one on each line.\n".write(to: Self.wordsFile, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(Self.wordsFile)
    }

    @objc private func openLearned() { NSWorkspace.shared.open(Learned.file) }

    @objc private func toggleNames() {
        namesOn.toggle()
        UserDefaults.standard.set(namesOn, forKey: "names")
    }

    @objc private func toggleTag() {
        tagOn.toggle()
        UserDefaults.standard.set(tagOn, forKey: "tag")
    }

    @objc private func toggleTidy() {
        tidyOn.toggle()
        UserDefaults.standard.set(tidyOn, forKey: "tidy")
    }

    /// Opens Terminal, as installing Claude Code and signing in both need one.
    @objc private func setUpClaude() {
        NSWorkspace.shared.open(Bundle.main.resourceURL!.appendingPathComponent("setup-claude.command"))
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { hud.show(.message, error.localizedDescription) }
    }

    @objc private func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
