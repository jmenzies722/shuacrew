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

    /// True when what the mic heard is just Shua's own answer coming back out of the speakers. One word is never
    /// called an echo (a bare "yes" must get through even if Shua said "yes" too).
    public static func echo(heard: String, spoken: String) -> Bool {
        let words = plain(heard)
        guard words.count >= 2 else { return false }
        let said = Set(plain(spoken))
        let own = words.filter { said.contains($0) }.count
        return words.count < 4 ? own == words.count : Double(own) / Double(words.count) >= 0.75
    }

    /// Your part of `heard` (from the first run of three words that aren't in `spoken`), or nil if it's all Shua.
    public static func novel(heard: String, spoken: String, run: Int = 3) -> String? {
        let said = Set(plain(spoken))
        let words = heard.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        let mine = words.map { w -> Bool in
            let p = plain(w)
            return !p.isEmpty && !p.allSatisfy { said.contains($0) }
        }
        guard words.count >= run else { return nil }
        for i in 0...(words.count - run) where mine[i..<(i + run)].allSatisfy({ $0 }) {
            return words[i...].joined(separator: " ")
        }
        return nil
    }
}
