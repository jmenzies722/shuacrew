import Foundation

/// "Hey Shua": finding the name in what the on-device recognizer heard, and what was said after it.
public enum HeyShua {
    /// The recognizer rarely spells "Shua" the same way twice; these are the ways it writes it.
    static let names = ["shua", "shewa", "schwa", "shwa", "shuah", "shoua", "shooa", "shoah", "shoa", "sua", "shoe a", "shoo a", "shu a"]
    static let greetings = ["hey", "hay", "hi", "okay", "ok", "yo"]

    /// A greeting word is in there: worth asking Whisper whether the name followed.
    public static func greeted(_ heard: String) -> Bool {
        heard.lowercased().split(whereSeparator: { !$0.isLetter }).contains { greetings.contains(String($0)) }
    }

    /// The words Whisper should spell right, from what Shua has learned about this Mac: app and people names out
    /// of the profile's Apps and People sections. Capped, because Whisper reads only a short prompt.
    public static func vocabulary(profile: String, limit: Int = 40) -> [String] {
        var out: [String] = [], seen = Set<String>(), on = false
        for line in profile.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("## ") { on = line.hasPrefix("## Apps") || line.hasPrefix("## People"); continue }
            guard on else { continue }
            for piece in line.split(whereSeparator: { ",:;()·|".contains($0) }) {
                let name = piece.trimmingCharacters(in: CharacterSet(charactersIn: " -*•.\t"))
                let words = name.split(separator: " ")
                guard (1...3).contains(words.count), name.count <= 28, let first = name.first, first.isUppercase, !name.contains("@"), !name.contains(where: \.isNumber) else { continue }
                if seen.insert(name.lowercased()).inserted { out.append(name) }
                if out.count >= limit { return out }
            }
        }
        return out
    }

    /// The words after the last "hey shua" in `heard` ("" when the name is all that was said); nil when it isn't there.
    public static func match(_ heard: String) -> String? {
        let words = heard.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        let plain = words.map { $0.lowercased().filter { $0.isLetter } }
        var found: Int?
        var i = 0
        while i < plain.count {
            if greetings.contains(plain[i]) {
                for name in names {
                    let parts = name.split(separator: " ").map(String.init)
                    if Array(plain[(i + 1)...].prefix(parts.count)) == parts { found = max(found ?? 0, i + 1 + parts.count) }
                }
            }
            i += 1
        }
        guard let after = found else { return nil }
        return words[min(after, words.count)...].joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
    }
}

/// Talking over Shua. The mic hears Shua's own voice too, so loudness can't tell who is speaking; the words can.
/// What the recognizer heard is compared with what Shua is saying: three words in a row that Shua didn't say are you.
public enum BargeIn {
    static func plain(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
    }

    /// Words that carry no meaning alone. Three of them in a row are never taken for you: a misheard "what should
    /// I" comes back as "which should I".
    static let function: Set<String> = ["a", "an", "the", "i", "i'm", "i'll", "i've", "i'd", "you", "you're", "you'll", "you've", "your", "we", "we're", "it", "it's", "its", "he", "she", "they",
        "them", "their", "me", "my", "our", "us", "this", "that", "these", "those", "there", "here", "is", "are", "was", "were", "be", "been", "am", "do", "does", "did", "have", "has", "had",
        "will", "would", "can", "could", "should", "shall", "may", "might", "must", "to", "of", "in", "on", "at", "by", "for", "from", "with", "as", "and", "or", "but", "so", "if", "then",
        "than", "which", "what", "who", "when", "where", "why", "how", "about", "into", "up", "out", "just", "not", "also", "too", "very", "some", "any", "all", "one"]

    /// How numbers, money and addresses come out of a voice: "$8.96" is written once and heard as "eight dollars
    /// and ninety six".
    static let numberish: Set<String> = ["zero", "oh", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen",
        "sixteen", "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "million", "billion", "point",
        "and", "dollar", "dollars", "cent", "cents", "percent", "degrees", "am", "pm", "a.m", "p.m", "o'clock", "half", "quarter", "first", "second", "third"]
    static let soundAlike: [Set<String>] = [["right", "write", "rite"], ["to", "too", "two"], ["for", "four", "fore"], ["ate", "eight"], ["one", "won"], ["by", "buy", "bye"], ["no", "know"],
        ["there", "their", "they're"], ["your", "you're"], ["its", "it's"], ["here", "hear"], ["what", "which", "watt"], ["hi", "high", "hey"], ["see", "sea"], ["new", "knew"], ["our", "hour"],
        ["week", "weak"], ["mail", "male"], ["do", "due"], ["be", "bee"], ["would", "wood"], ["okay", "ok"]]

    /// Shua's answer as a listener might hear it back.
    public struct Voiced {
        var words: Set<String> = []
        var digits: [String] = []
        var numbers = false
        var address = false
    }

    public static func voiced(_ spoken: String) -> Voiced {
        var v = Voiced()
        for w in plain(spoken) {
            v.words.insert(w)
            // "jmenzies722" is heard in pieces.
            var run = "", wasDigit: Bool? = nil
            for c in w {
                let d = c.isNumber
                if let wasDigit, wasDigit != d { if run.count > 0 { v.words.insert(run); if wasDigit { v.digits.append(run) } }; run = "" }
                run.append(c); wasDigit = d
            }
            if let wasDigit, !run.isEmpty { v.words.insert(run); if wasDigit { v.digits.append(run) } }
        }
        v.numbers = !v.digits.isEmpty || spoken.contains("$") || spoken.contains("%") || v.words.contains { numberish.contains($0) && $0 != "and" && $0 != "second" && $0 != "first" }
        v.address = spoken.contains("@") || spoken.contains("://") || spoken.range(of: #"\w\.\w{2,4}\b"#, options: .regularExpression) != nil
        for group in soundAlike where !group.isDisjoint(with: v.words) { v.words.formUnion(group) }
        return v
    }

    /// Whether one heard word could be Shua's own: said outright, a number or address read aloud, or a near miss.
    static func own(_ word: String, _ v: Voiced) -> Bool {
        let w = word.hasSuffix("'s") ? String(word.dropLast(2)) : word
        if v.words.contains(w) || v.words.contains(word) { return true }
        // Any figure, when Shua's answer had figures in it: "8.96" comes back as "96", "896" or "8".
        if w.allSatisfy(\.isNumber) { return v.numbers }
        if v.numbers && numberish.contains(w) { return true }
        if v.address && ["at", "dot", "com", "org", "net", "slash", "dash", "underscore", "www", "http", "https"].contains(w) { return true }
        guard w.count >= 4 else { return false }
        for s in v.words where s.count >= 4 && abs(s.count - w.count) <= 2 {
            if s.commonPrefix(with: w).count >= max(4, min(s.count, w.count) - 2) { return true }
            if distance(s, w) <= (w.count >= 7 ? 2 : 1) { return true }
        }
        return false
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...max(1, a.count) where i <= a.count {
            var last = row[0]; row[0] = i
            for j in 1...max(1, b.count) where j <= b.count {
                let keep = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, last + (a[i - 1] == b[j - 1] ? 0 : 1))
                last = keep
            }
        }
        return row[b.count]
    }

    /// True when what the mic heard is just Shua's own answer coming back out of the speakers. One word is never
    /// called an echo (a bare "yes" must get through even if Shua said "yes" too).
    public static func echo(heard: String, spoken: String) -> Bool {
        let words = plain(heard)
        guard words.count >= 2 else { return false }
        let v = voiced(spoken)
        let own = words.filter { own($0, v) }.count
        return words.count < 4 ? own == words.count : Double(own) / Double(words.count) >= 0.75
    }

    /// Your part of `heard`, or nil if it's all Shua. You are heard from a run of three words in a row that Shua
    /// didn't say, at least two of them words that mean something.
    public static func novel(heard: String, spoken: String, run: Int = 3) -> String? {
        let v = voiced(spoken)
        let words = heard.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        guard words.count >= run else { return nil }
        // Per word: Shua's (a word that means something), filler (never proof either way), or new.
        let parts = words.map { plain($0) }
        let filler = parts.map { p in p.allSatisfy { function.contains($0) } }
        let shuas = parts.enumerated().map { i, p in !filler[i] && (p.isEmpty || p.allSatisfy { own($0, v) }) }
        var i = 0
        while i < words.count {
            guard !shuas[i] else { i += 1; continue }
            var j = i
            while j < words.count, !shuas[j] { j += 1 }
            let new = (i..<j).filter { !filler[$0] }
            if let first = new.first, new.count >= 2, j - first >= run {
                // Take the words just before too, back to where Shua was clearly still talking (two of its words together).
                var start = first
                while start > 0 {
                    if shuas[start - 1] && (start < 2 || shuas[start - 2]) { break }
                    start -= 1
                }
                return words[start...].joined(separator: " ")
            }
            i = j
        }
        return nil
    }
}
