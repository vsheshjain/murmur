import AppKit
import ApplicationServices
import Carbon

/// Names and special terms you can see on screen, used to put right words that were written as they sound:
/// "kneel spear" for "Neel's PR", "a w s" for "AWS", "git hub" for "GitHub". The matching happens on this Mac.
struct ScreenTerms {
    private struct Term { let text, sound, bones: String; let isName: Bool }
    private var terms: [Term] = []
    private var phrases: [(text: String, sound: String, vowel: Character?)] = []
    private var joined: [String: String] = [:]      // "github": "GitHub", for terms said as several words
    private var short: [String: String] = [:]       // "aws": "AWS"

    init(_ lines: [String]) {
        var seen = Set<String>()
        for line in lines {
            for code in Self.matches(#"[A-Za-z0-9]+(?:_[A-Za-z0-9]+){2,}"#, line) { joined[Self.plain(code)] = code }
            let at = Self.matches(Self.word, line, ranges: true), words = at.map { String(line[$0]) }
            for (i, word) in words.enumerated() {
                let term = Self.base(word), isShort = Self.isShort(term), parts = Self.parts(term)
                guard term.count >= (isShort ? 2 : 4) || term.count == 3 && term.first!.isUppercase else { continue }
                let first = term.first!.isUppercase, small = term.dropFirst().contains(where: \.isLowercase)
                // Common names are in the dictionary too. A capital in the middle of a sentence gives them away.
                let inside = first && small && i > 0 && !line[at[i - 1].upperBound..<at[i].lowerBound].contains { ".!?:".contains($0) }
                    && i + 1 < words.count && words[i + 1].first!.isLowercase
                if isShort {
                    guard term.count <= 6 else { continue }   // longer ones are mostly headings
                    short[term.lowercased()] = term
                } else if parts > 1 {                         // GitHub, useTaskStore; not "logIn", which people also just say
                    guard first || parts > 2 else { continue }
                    joined[Self.plain(term)] = term
                } else {
                    guard inside || !Self.isOrdinary(term) else {
                        // Long words the dictionary knows, such as "metoprolol", only put right words that it does not know.
                        let plain = term.lowercased(), bones = Self.bones(plain)
                        if term.count >= 7, bones.count >= 4, seen.insert(plain).inserted {
                            terms.append(Term(text: plain, sound: Self.sound(plain), bones: bones, isName: false))
                        }
                        continue
                    }
                    joined[Self.plain(term)] = term
                }
                if !isShort, seen.insert(term).inserted {
                    terms.append(Term(text: term, sound: Self.sound(term), bones: Self.bones(term), isName: first && small))
                }
                // The term with one or two neighbours, as they stand on screen.
                guard !isShort else { continue }
                for r in [i...(i + 1), i...(i + 2), (i - 1)...i] where r.lowerBound >= 0 && r.upperBound < words.count {
                    let part = Array(words[r]), text = part.joined(separator: " "), sound = part.map(Self.bones).joined()
                    // Commas and the like between the words mean they are not one phrase.
                    guard sound.count >= 4, line.contains(text), seen.insert(text).inserted else { continue }
                    phrases.append((text, sound, Self.vowel(part[0])))
                }
            }
        }
    }

    var count: Int { terms.count + short.count }

    /// Puts the terms in, and says which ones it used.
    func fix(_ text: String) -> (text: String, used: [String]) {
        guard count > 0 else { return (text, []) }
        var out = "", from = text.startIndex, used: [String] = [], i = 0
        let at = Self.matches(Self.word, text, ranges: true), heard = at.map { String(text[$0]) }
        func put(_ new: String, upTo last: Int) {
            out += text[from..<at[i].lowerBound] + new
            from = at[last].upperBound
            used.append(new)
            i = last + 1
        }
        next: while i < heard.count {
            let before = i > 0 ? heard[i - 1].lowercased() : "", article = Self.articles.contains(before)
            for n in stride(from: min(6, heard.count - i), through: 1, by: -1) {
                let part = Array(heard[i..<(i + n)]), said = String(text[at[i].lowerBound..<at[i + n - 1].upperBound])
                let letters = Self.plain(part.joined())
                // Spelled out: "A W S", "A.W.S.", or "aws".
                if n > 1 ? part.allSatisfy({ $0.count == 1 }) : !Self.isOrdinary(said), !said.contains(","), let s = short[letters] {
                    if said != s { put(s, upTo: i + n - 1); continue next }
                    break
                }
                guard !said.contains(where: { ",.!?;:\n".contains($0) }) else { continue }
                // The same letters, split or with other capitals: "work tree", "github".
                if let t = joined[letters], n > 1 || t != t.lowercased() {
                    if said != t { put(t, upTo: i + n - 1); continue next }
                    break
                }
                guard n <= 4 else { continue }
                let sound = part.map(Self.bones).joined(), vowel = Self.vowel(part[0])
                guard sound.count >= 4 else { continue }
                // Several words that sound just like a phrase on screen. "the cloud code" is not "Claude Code".
                if let p = phrases.first(where: { $0.sound == sound && $0.vowel == vowel }), !(article && part.allSatisfy(Self.isOrdinary)) {
                    if said.lowercased() != p.text.lowercased() { put(p.text, upTo: i + n - 1); continue next }
                    break
                }
                // Several words that sound just like one long term: "at electasis".
                if n > 1, let t = terms.first(where: { $0.bones == sound && Self.vowel($0.text) == vowel }), !part.allSatisfy(Self.isOrdinary) {
                    put(t.text, upTo: i + n - 1); continue next
                }
            }
            // One word. An ordinary word is only taken for a name where a person belongs: "ask kneel", "kneel needs".
            let word = Self.base(heard[i]), owns = heard[i].count > word.count
            // The speech model gives a capital to what it takes for a name, so "Surish" counts as one.
            let capital = i > 0 && word.first!.isUppercase && !article && word.dropFirst().contains(where: \.isLowercase)
                && !text[at[i - 1].upperBound..<at[i].lowerBound].contains { ".!?:\n".contains($0) }
            if word.count > 1, !terms.contains(where: { $0.text.lowercased() == word.lowercased() }) {
                let same = terms.filter { t in
                    t.sound == Self.sound(word) || t.bones == Self.bones(word) && t.bones.count >= (t.isName ? 2 : 3) && Self.starts(t.text, word)
                }
                if let t = same.first {
                    let unknown = !Self.isOrdinary(word) || capital && t.isName
                    let after = i + 1 < heard.count ? heard[i + 1].lowercased() : ""
                    let person = t.isName && t.sound == Self.sound(word)
                        && (Self.toPeople.contains(before) || Self.byPeople.contains(after) || owns && !article)
                    if unknown || person { put(t.text + (owns ? "'s" : ""), upTo: i); continue }
                }
            }
            i += 1
        }
        return (out + text[from...], used)
    }

    private static let toPeople: Set = ["ask", "asked", "asking", "tell", "told", "telling", "message", "messaged", "ping", "pinged", "email", "emailed",
                                        "remind", "thank", "hey", "hi", "hello", "dear", "did", "does", "mr", "ms", "cc"]
    private static let byPeople: Set = ["needs", "wants", "said", "says", "asked", "asks", "thinks", "knows", "sent", "wrote", "replied", "told", "agreed",
                                        "pushed", "reviewed", "approved", "mentioned"]
    private static let articles: Set = ["the", "a", "an", "this", "that", "some", "no", "any"]

    private static let word = #"[A-Za-z][A-Za-z0-9]*(?:['’][A-Za-z]+)?"#
    private static func matches(_ pattern: String, _ s: String, ranges: Bool) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = [], from = s.startIndex
        while let r = s.range(of: pattern, options: .regularExpression, range: from..<s.endIndex) { found.append(r); from = r.upperBound }
        return found
    }
    private static func matches(_ pattern: String, _ s: String) -> [String] { matches(pattern, s, ranges: true).map { String(s[$0]) } }
    private static func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    private static func isShort(_ s: String) -> Bool { s.count > 1 && s == s.uppercased() }
    /// How many words are joined in one: 2 for GitHub, 3 for useTaskStore.
    private static func parts(_ s: String) -> Int {
        let c = Array(s)
        return 1 + zip(c, c.dropFirst()).filter { ($0.isLowercase || $0.isNumber) && $1.isUppercase }.count
    }
    private static func starts(_ a: String, _ b: String) -> Bool { sound(a).first == sound(b).first }

    // MARK: how words sound

    /// Without the 's at the end.
    private static func base(_ word: String) -> String { word.replacingOccurrences(of: #"['’][sS]$"#, with: "", options: .regularExpression) }

    nonisolated(unsafe) private static var checked: [String: Bool] = [:]   // main thread only, like the spelling checker
    private static func isOrdinary(_ word: String) -> Bool {
        guard Thread.isMainThread else { return DispatchQueue.main.sync { isOrdinary(word) } }
        let word = word.lowercased()
        if let known = checked[word] { return known }
        let ok = NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        if checked.count > 20_000 { checked = [:] }
        checked[word] = ok
        return ok
    }

    /// The consonants you hear. Capitals are spelled out, so "PR" and "pier" are both PR.
    static func bones(_ word: String) -> String {
        if word.count > 1, word == word.uppercased() {
            let letters: [Character: String] = ["C": "S", "G": "J", "H": "C", "Q": "K", "X": "KS", "Z": "S", "W": "DBL", "A": "", "E": "", "I": "", "O": "", "U": "", "Y": ""]
            return word.filter(\.isLetter).map { letters[$0] ?? String($0) }.joined()
        }
        return sound(word).filter { !"aeiouy".contains($0) }
    }

    private static func vowel(_ word: String) -> Character? { sound(word).first { "aeiouy".contains($0) } }

    /// A rough spelling of the sound: capitals for consonants, small letters for vowels. "Neel", "kneel" and "neal" are all NiL.
    static func sound(_ word: String) -> String {
        var s = word.lowercased().filter(\.isLetter)
        if s.count == 1, let spoken = ["b": "be", "c": "see", "g": "jee", "q": "ku", "u": "yu"][s] { return sound(spoken + "h") }
        for (a, b) in [("pn", "n"), ("kn", "n"), ("wr", "r"), ("ps", "s")] where s.hasPrefix(a) { s = b + s.dropFirst(2) }
        if s.count > 3, s.hasSuffix("e"), !s.hasSuffix("ee") { s.removeLast() }
        for (a, b) in [("tch", "C"), ("sch", "SK"), ("sh", "X"), ("ch", "C"), ("ph", "F"), ("th", "T"), ("gh", ""), ("ck", "K"), ("qu", "KW"), ("x", "KS"),
                       ("ce", "Se"), ("ci", "Si"), ("cy", "Si"), ("c", "K"), ("q", "K"), ("z", "S"),
                       ("ee", "i"), ("ea", "i"), ("ie", "i"), ("ei", "i"), ("ey", "i"), ("ai", "y"), ("ay", "y"), ("oo", "u"), ("au", "o"), ("aw", "o"), ("ou", "o"), ("ow", "o"), ("oa", "o")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        var out = ""
        for c in s {
            let v = "aeiouy".contains(c), u = v ? c : Character(c.uppercased())
            if "HW".contains(u), !out.isEmpty { continue }   // hardly heard inside a word
            if out.last != u { out.append(u) }
        }
        return out
    }

    // MARK: reading the screen

    /// The text in the window you are in, through Accessibility. Reads from the bottom up, where a chat's latest message is.
    /// Nothing is read while a password field or secure keyboard entry is in use, and it stops after `limit` seconds.
    static func read(_ app: NSRunningApplication?, limit: Double = 0.9) -> [String] {
        guard let app, !IsSecureEventInputEnabled() else { return [] }
        let end = ContinuousClock.now + .seconds(limit), element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.3)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return [] }
        var stack = [window as! AXUIElement], lines: [String] = [], letters = 0, visited = 0
        let wanted = [kAXRoleAttribute, kAXSubroleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXChildrenAttribute] as CFArray
        while let e = stack.popLast(), visited < 4000, letters < 20_000, ContinuousClock.now < end {
            visited += 1
            AXUIElementSetMessagingTimeout(e, 0.2)
            var got: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e, wanted, [], &got) == .success, let v = got as? [AnyObject], v.count == 5 else { continue }
            if v[1] as? String == kAXSecureTextFieldSubrole { return [] }
            for text in [v[2] as? String, v[3] as? String].compactMap({ $0 }) where text.count > 1 {
                let part = String(text.suffix(3000))
                letters += part.count
                lines += part.split(separator: "\n").map(String.init)
            }
            if let children = v[4] as? [AXUIElement] { stack += children }
        }
        return lines
    }
}

/// Terms Murmur has put in for you before, so they also work when they are not on screen. Only the words themselves are kept,
/// in a file on this Mac that you can open and edit from the menu.
enum Learned {
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Murmur/learned.txt")
    private static let lock = NSLock()

    static func all() -> [String] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") }
    }

    /// The newest 300 stay.
    static func add(_ new: [String]) {
        guard !new.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let clean = new.map { $0.replacingOccurrences(of: #"['’]s$"#, with: "", options: .regularExpression) }
        let list = (all().filter { !clean.contains($0) } + NSOrderedSet(array: clean).array.compactMap { $0 as? String }).suffix(300)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? ("# Words Murmur learned from your screen. Delete any that are wrong.\n" + list.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}

/// The terms for one recording, gathered while you talk.
final class TermsReader: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private var terms: ScreenTerms?   // read only after `done`

    init(_ app: NSRunningApplication?, own: [String]) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let clock = ContinuousClock.now, lines = ScreenTerms.read(app), read = ContinuousClock.now
            let more = own + Learned.all()
            // The spelling checker belongs to the main thread.
            DispatchQueue.main.async { [self] in
                let start = ContinuousClock.now, found = ScreenTerms(lines + more)
                terms = found
                Log.add(String(format: "screen: %d lines, %d terms, read %.2f s, sorted %.2f s", lines.count, found.count,
                               (read - clock) / .seconds(1), (ContinuousClock.now - start) / .seconds(1)))
                done.signal()
            }
        }
    }

    /// Nil if they are not ready almost at once: the text matters more.
    func get() -> ScreenTerms? {
        guard done.wait(timeout: .now() + 0.1) == .success else { return nil }
        done.signal()
        return terms
    }
}
