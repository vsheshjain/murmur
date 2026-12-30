import AVFoundation
import AppKit

/// Fast checks for the parts that need no microphone: `Murmur --test`.
enum SelfTest {
    @MainActor static func run() {
        var failed = 0
        func check(_ name: String, _ got: String, _ want: String) {
            if got != want { failed += 1; print("FAIL \(name): got \(got.debugDescription), want \(want.debugDescription)") }
        }
        check("filler start", Cleanup.run("Um, so we should go."), "So we should go.")
        check("filler middle", Cleanup.run("We should, uh, go now."), "We should, go now.")
        check("filler inside word", Cleanup.run("The umbrella hummed."), "The umbrella hummed.")
        check("new line", Cleanup.run("Hi Sam. New line. thanks for coming."), "Hi Sam.\nThanks for coming.")
        check("new paragraph", Cleanup.run("First point. New paragraph. Second point."), "First point.\n\nSecond point.")
        check("new line as words", Cleanup.run("We launched a new line of shoes."), "We launched a new line of shoes.")
        check("list, spoken numbers", Cleanup.list("Let's try to create a simple list: one Apple, two banana, 3 cat, four dog.") ?? "nil",
              "Let's try to create a simple list:\n1. Apple\n2. Banana\n3. Cat\n4. Dog")
        check("list, mixed numbers", Cleanup.list("List down three things for me. One, I have to wake up tomorrow. Second, I have to see the dentist. Third I have to meet a friend.") ?? "nil",
              "List down three things for me:\n1. I have to wake up tomorrow\n2. I have to see the dentist\n3. I have to meet a friend")
        for text in ["We have one cat, two dogs, three birds.", "One of the two people had three dogs.", "Buy these things: one milk, two eggs, no, sorry, bread, three rice.",
                     "The first time, I ran. It was fun."] {
            check("not a simple list: \(text)", Cleanup.list(text) ?? "nil", "nil")
        }
        check("cut-off dots", Cleanup.run("This is a new kind of test..."), "This is a new kind of test.")
        for (text, tidy) in [("What's up? How's everything going?", false), ("So let's see who's faster: Granola or Murmur, right?", false),
                             ("Please ask Cliora to send the film by Friday.", false), ("I have one question for you.", false),
                             ("Let's make a list: one Apple, two banana.", true), ("Move it to Wednesday, no, sorry, Thursday.", true),
                             ("First, milk. Second, eggs.", true), ("I went to to the shop.", true), ("मैं घर जा रहा हूँ।", true)] {
            check("tidy needed: \(text)", "\(Cleanup.needsTidy(text))", "\(tidy)")
        }
        check("numbers", Cleanup.run("It costs 3.50 today."), "It costs 3.50 today.")
        check("number fix: 1,00 requests, 20,00 cups and 100,00 people.", Cleanup.run("1,00 requests, 20,00 cups and 100,00 people."), "1,000 requests, 20,000 cups and 100,000 people.")
        check("number fix: It costs 1,00 $ in total.", Cleanup.run("It costs 1,00 $ in total."), "It costs $1,000 in total.")
        check("number fix: The price is 1.50 $.", Cleanup.run("The price is 1.50 $."), "The price is $1.50.")
        check("number fix: We had 2,500, then 1,00,000 and 3,000.", Cleanup.run("We had 2,500, then 1,00,000 and 3,000."), "We had 2,500, then 1,00,000 and 3,000.")
        check("number fix: It costs $5 now.", Cleanup.run("It costs $5 now."), "It costs $5 now.")
        check("hindi", Cleanup.run("मैं घर जा रहा हूँ।"), "मैं घर जा रहा हूँ।")
        check("filler ends sentence", Cleanup.run("We left, um. Then it rained uh."), "We left. Then it rained.")
        check("filler starts sentence", Cleanup.run("I left. Um, uh, so we stopped."), "I left. So we stopped.")
        check("leading dot", Cleanup.run(".NET is fine."), ".NET is fine.")
        check("only filler", Cleanup.run("Um."), "")

        /// d = key down, u = key up, k = another key, e = Esc; numbers are seconds.
        func keys(_ steps: [(Character, Double)]) -> String {
            let h = Hotkey(key: .rightOption)
            var log = ""
            h.onStart = { log += "S" }; h.onStop = { log += "P" }; h.onCancel = { log += "C" }
            for (k, t) in steps {
                switch k {
                case "d": h.change(down: true, at: t)
                case "u": h.change(down: false, at: t)
                default: h.keyDown(k == "e" ? 53 : 14)
                }
            }
            return log
        }
        check("hold", keys([("d", 1), ("u", 3)]), "SP")
        check("single tap", keys([("d", 1), ("u", 1.1)]), "SC")
        check("double tap, stop", keys([("d", 1), ("u", 1.1), ("d", 1.3), ("u", 1.4), ("d", 9), ("u", 9.1)]), "SCSP")
        check("typing while hands-free", keys([("d", 1), ("u", 1.1), ("d", 1.3), ("u", 1.4), ("k", 2), ("d", 9), ("u", 9.1)]), "SCSP")
        check("hands-free, Esc", keys([("d", 1), ("u", 1.1), ("d", 1.3), ("u", 1.4), ("e", 5)]), "SCSC")
        check("shortcut", keys([("d", 1), ("k", 1.2), ("u", 2), ("d", 5), ("u", 7)]), "SCSP")
        check("missed key-up, hands-free stop", keys([("d", 1), ("u", 1.1), ("d", 1.3), ("u", 1.4), ("d", 9), ("d", 12), ("u", 14)]), "SCSPSP")
        check("quick tap after a hold", keys([("d", 1), ("u", 3), ("d", 3.1), ("u", 3.2)]), "SPSC")

        // Real events, made but never sent.
        func event(_ code: CGKeyCode, _ down: Bool, _ flags: UInt64, _ type: CGEventType? = nil, mark: Int64 = 0) -> NSEvent {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)!
            if let type { e.type = type }
            e.flags = CGEventFlags(rawValue: flags)
            e.timestamp = DispatchTime.now().uptimeNanoseconds
            e.setIntegerValueField(.eventSourceUserData, value: mark)
            return NSEvent(cgEvent: e)!
        }
        var log = ""
        let h = Hotkey(key: .rightOption)
        h.onStart = { log += "S" }; h.onStop = { log += "P" }; h.onCancel = { log += "C" }
        h.handle(event(61, true, 0x80040, .flagsChanged))
        h.handle(event(9, true, 0x100000, mark: Paste.mark))
        check("our own paste is no shortcut", log, "S")
        Thread.sleep(forTimeInterval: 0.35)
        h.handle(event(61, false, 0x80020, .flagsChanged))
        check("release with left Option held", log, "SP")
        log = ""
        h.change(down: true, at: 1)
        for _ in 0..<9 { h.checkHeld(false, at: 2) }
        check("key state never reported", log, "S")
        h.checkHeld(true, at: 3)
        for _ in 0..<9 { h.checkHeld(false, at: 4) }
        check("swallowed key-up", log, "SP")

        // A private clipboard, and no key press.
        Paste.board = NSPasteboard.withUniqueName()
        Paste.copy("yours")
        Paste.insert("one") {}
        Paste.insert("two") {}
        check("pasted text", Paste.board.string(forType: .string) ?? "", "two")
        Paste.restore()
        check("clipboard back after two pastes", Paste.board.string(forType: .string) ?? "", "yours")
        Paste.insert("three") {}
        Paste.copy("newer")
        Paste.restore()
        check("newer copy stays", Paste.board.string(forType: .string) ?? "", "newer")
        Paste.board.releaseGlobally()

        // Sound that is only on the last channel, in small pieces, must come out whole.
        for channels: UInt32 in [1, 2, 4] {
            let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels)!
            let from = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, interleaved: false, channelLayout: layout)
            let resampler = Resampler(from: from)!
            var out: [Float] = [], t = 0
            while t < 44_100 {
                let b = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: 441)!
                b.frameLength = 441
                for i in 0..<441 {
                    for c in 0..<Int(channels) { b.floatChannelData![c][i] = c == Int(channels) - 1 ? sin(Float(t + i) * 2 * .pi * 440 / 44_100) : 0 }
                }
                t += 441
                out += resampler.run(b)
            }
            // Joins between pieces would show as jumps larger than a 440 Hz tone can make.
            let gain = 1 / Float(channels), jump = zip(out.dropFirst(), out).map { abs($0 - $1) }.max() ?? 9
            let good = abs(out.count - 16_000) < 100 && (out.max() ?? 0) > 0.95 * gain && jump < 0.18 * gain
            check("sound, \(channels) channels", good ? "good" : "\(out.count) samples, peak \(out.max() ?? 0), jump \(jump)", "good")
        }

        let engine = Engine(folder: Bundle.main.resourceURL!.appendingPathComponent("models"))
        check("no sound at all", (try? engine.transcribe([], lang: engine.detect([]), vocabulary: "Cliora")) ?? "error", "")

        let screen = ScreenTerms(["The fix for Neel is ready on your Mac. Should I push it to Neel's PR, 12? Also, Suresh is asking which AWS network",
                                  "ranges need to reach the test servers.", "Voice server", "Relay", "Ask Claude"])
        for (heard, want) in [("Yeah, push it to kneel spear.", "Yeah, push it to Neel's PR."), ("Yeah, push it to Kneel Spira.", "Yeah, push it to Neel's PR."),
                              ("Push it to Kneel's PR.", "Push it to Neel's PR."), ("Ask kneel which ranges he needs.", "Ask Neel which ranges he needs."),
                              ("Which network ranges neal needs.", "Which network ranges Neel needs."), ("Tell Surish it is done.", "Tell Suresh it is done."),
                              ("I had to kneel, it is low in here.", "I had to kneel, it is low in here."), ("The kneel pad looks wrong.", "The kneel pad looks wrong."),
                              ("I will kneel here. Spare me.", "I will kneel here. Spare me."), ("It is really in the cloud.", "It is really in the cloud."),
                              ("The kneel's too much.", "The kneel's too much."), ("I met Claire at the Cloud summit.", "I met Claire at the Cloud summit."), ("Can you ask Maya and Relay?", "Can you ask Maya and Relay?"), ("Neel is here, and Suresh too.", "Neel is here, and Suresh too.")] {
            check("term: \(heard)", screen.fix(heard).text, want)
        }

        let work = ScreenTerms(["Merge the worktree into GitHub, then set useTaskStore and MAX_LOG_LEVEL on AWS.", "CT shows a pneumothorax and mild atelectasis.",
                                "Start metoprolol 25 mg.", "Wispr Flow", "Claude Code", "The API runs on kubectl."])
        for (heard, want) in [("Open the work tree on github.", "Open the worktree on GitHub."), ("Call use task store first.", "Call useTaskStore first."),
                              ("Set max log level.", "Set MAX_LOG_LEVEL."), ("It runs on A W S.", "It runs on AWS."), ("Check the aws bill.", "Check the AWS bill."),
                              ("There is a numothorax.", "There is a pneumothorax."), ("Mild at electasis.", "Mild atelectasis."), ("Start metoprolal today.", "Start metoprolol today."),
                              ("I tried Wisper Flow.", "I tried Wispr Flow."), ("A mild shower started.", "A mild shower started."), ("Kiran merged it.", "Kiran merged it."), ("I use cloud code daily.", "I use Claude Code daily."),
                              ("The cloud code runs in the cloud.", "The cloud code runs in the cloud."), ("I want a tree and a pie.", "I want a tree and a pie."),
                              ("Kubectl is set. We were at work.", "Kubectl is set. We were at work.")] {
            check("term: \(heard)", work.fix(heard).text, want)
        }

        // Stand-ins for claude: they print an answer, then behave badly.
        func tidy(_ name: String, _ script: String, _ want: String?, within: Double, limit: Double = 1) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("murmur-test-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: file) }
            try? ("#!/bin/sh\n" + script).write(to: file, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            var got: String?
            let took = ContinuousClock().measure { got = Tidy(program: file.path)?.run("hi there", TypingContext(), words: "", limit: limit) }
            check(name, got ?? "none", want ?? "none")
            if took > .seconds(within) { check(name + ", time", "\(took)", "under \(within) s") }
        }
        let answer = #"read line; echo '{"type":"system"}'; echo '{"type":"result","is_error":false,"result":"Hi there."}'; "#
        tidy("answer, slow exit", answer + "exec sleep 5", "Hi there.", within: 0.8)
        tidy("answer in two parts", #"read line; printf '{"type":"result","is_error":'; sleep 0.2; echo 'false,"result":"Hi."}'"#, "Hi.", within: 0.9)
        tidy("no answer", "exec sleep 5", nil, within: 1.5)
        tidy("ignores being stopped", "trap '' TERM; while :; do sleep 0.2; done", nil, within: 1.5)
        tidy("exits at once", "exit 1", nil, within: 0.8)
        tidy("error answer", #"read line; echo '{"type":"result","is_error":true,"result":"Log in"}'"#, nil, within: 0.8)
        for _ in 0..<20 { _ = Tidy(program: "/bin/cat") }   // quick taps
        Thread.sleep(forTimeInterval: 2.5)
        var left = [pid_t](repeating: 0, count: 64)
        let bytes = proc_listchildpids(getpid(), &left, Int32(left.count * MemoryLayout<pid_t>.size))
        check("processes left over", "\(max(0, bytes))", "0")
        print(failed == 0 ? "All checks passed" : "\(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
