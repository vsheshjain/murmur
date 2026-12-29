import Foundation

/// Turns raw speech text into what you would have typed.
enum Cleanup {
    static func run(_ raw: String) -> String {
        var s = raw
        let filler = #"(?:um+|uh+|uhm+|erm+|hmm+)\b"#
        // A filler that ends a sentence leaves the full stop: "We left, um." is "We left."
        s = sub(s, #"(?i)(?<=\w),?\s+"# + filler + #"(?=[.?!](?:\s|$))"#, "")
        // Other fillers, with the comma that usually follows them. The next word takes over a capital: "Um, so" is "So".
        while let r = s.range(of: #"(?:^|(?<=[.?!]\s)|(?<=\n))(?i:"# + filler + #")[,.…]*\s+\p{Ll}"#, options: .regularExpression) {
            s.replaceSubrange(r, with: s[r].last!.uppercased())
        }
        s = sub(s, #"(?i)(^|[\s,])"# + filler + #"[,.…]*(?=\s|$)"#, "$1")
        // Spoken line breaks, only as a phrase of their own, so "a new line of shoes" stays.
        s = sub(s, #"(?i)(^|[.,!?;:])\s*new paragraph(?:[.,!?;:]+\s*|\s*$)"#, "$1\n\n")
        s = sub(s, #"(?i)(^|[.,!?;:])\s*new ?line(?:[.,!?;:]+\s*|\s*$)"#, "$1\n")
        s = sub(s, #"[,;:]\n"#, "\n")
        s = sub(s, #"[ \t]+([,.!?;:])"#, "$1")
        s = sub(s, #",\s*,"#, ",")
        s = sub(s, #"^(?:[\s,;:]|\.(?=\s))+(?=\S)"#, startsWithBreak(s) ? "\n" : "")
        s = sub(s, #"[ \t]{2,}"#, " ")
        s = sub(s, #"[ \t]*\n[ \t]*"#, "\n")
        s = numbers(s)
        return endProperly(capitalizeStarts(s.trimmingCharacters(in: .whitespaces)))
    }

    /// TinyASR drops a zero from round thousands ("1,00" for one thousand) and puts the dollar sign last ("1.50 $").
    static func numbers(_ s: String) -> String {
        let zero = sub(s, #"(?<![\d,.])(\d{1,3}),00(?![\d,]|\.\d)"#, "$1,000")
        return sub(zero, #"(?<![\d,.$])(\d+(?:[,.]\d+)*) \$(?!\s?\d)"#, "\\$$1")
    }

    /// TinyASR ends with "..." when the sound stops soon after the last word.
    static func endProperly(_ s: String) -> String { sub(s, #"\s*(\.\.\.|…)\s*$"#, ".") }

    private static let slips = #"\b(no,? sorry|sorry,|i mean|scratch that|make that|wait|rather|actually|um+|uh+|erm+)\b|, no\b|\b(\w+),? \2\b"#

    /// Lays out a counted list ("one, milk, two, eggs") without Claude. Nil unless it clearly is one.
    static func list(_ s: String) -> String? {
        guard s.range(of: slips, options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        let numbers = ["1|one|first(?:ly)?", "2|two|second(?:ly)?", "3|three|third(?:ly)?", "4|four|fourth", "5|five|fifth",
                       "6|six|sixth", "7|seven|seventh", "8|eight|eighth", "9|nine|ninth", "10|ten|tenth"]
        var cuts: [Range<String.Index>] = [], from = s.startIndex, firstIsSetOff = false
        for n in numbers {
            // Each number comes after punctuation, as in "..., two, eggs".
            guard let r = s.range(of: "(?i)(?:^|(?<=[.,:;!?]\\s))(?:\(n))\\b[,.:]?\\s+", options: .regularExpression, range: from..<s.endIndex) else { break }
            if cuts.isEmpty { firstIsSetOff = s[r].contains { ",.:".contains($0) } }
            cuts.append(r)
            from = r.upperBound
        }
        let intro = cuts.first.map { s[..<$0.lowerBound].trimmingCharacters(in: .whitespaces) } ?? ""
        let announced = intro.range(of: #"(?i)\b(list|things|points|steps|items|ideas|reasons|tasks|following)\b"#, options: .regularExpression) != nil
        guard cuts.count >= 3, announced || firstIsSetOff else { return nil }   // not "one cat, two dogs, three birds"
        let ends = cuts.dropFirst().map(\.lowerBound) + [s.endIndex]
        let trim = CharacterSet(charactersIn: " ,.;:\n")
        let items = zip(cuts, ends).map { s[$0.upperBound..<$1].trimmingCharacters(in: trim) }
        // More than one sentence in an item, or none at all: not simple enough.
        guard items.allSatisfy({ !$0.isEmpty && $0.range(of: #"[.!?]\s"#, options: .regularExpression) == nil }) else { return nil }
        let lines = items.enumerated().map { "\($0 + 1). \($1.prefix(1).uppercased() + $1.dropFirst())" }
        return ([intro.isEmpty ? nil : intro.trimmingCharacters(in: trim) + ":"].compactMap { $0 } + lines).joined(separator: "\n")
    }

    /// Whether the text has something only Claude can put right. Plain sentences skip it and paste at once.
    static func needsTidy(_ raw: String) -> Bool {
        func count(_ pattern: String) -> Int {
            let r = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
            return r.numberOfMatches(in: raw, range: NSRange(raw.startIndex..., in: raw))
        }
        if raw.unicodeScalars.contains(where: { $0.value > 0x0900 && $0.value < 0x0980 }) { return true }   // Hindi: these cues are English
        return count(#"\b(one|two|three|four|five|first|second|third|fourth|fifth|next|lastly|[1-9])(ly)?\b"#) >= 2   // a list or a time
            || count(#"\b(list|bullet|points?|steps?|things)\b"#) > 0
            || count(slips) > 0
            || raw.split(separator: " ").count > 60   // long enough to need paragraphs
    }

    private static func startsWithBreak(_ s: String) -> Bool { s.first == "\n" }

    private static func sub(_ s: String, _ pattern: String, _ to: String) -> String {
        s.replacingOccurrences(of: pattern, with: to, options: .regularExpression)
    }

    private static func capitalizeStarts(_ s: String) -> String {
        var out = "", start = true
        for c in s {
            if start, c.isLetter { out += c.uppercased(); start = false; continue }
            if c.isNumber { start = false }
            if c == "\n" || c == "?" || c == "!" { start = true }
            out.append(c)
        }
        return out
    }
}
