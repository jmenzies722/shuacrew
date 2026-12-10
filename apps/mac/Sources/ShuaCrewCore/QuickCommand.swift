import Foundation

/// Things said often enough that they should happen instantly, on the Mac, without asking Claude: music, volume,
/// timers, opening an app, dark mode, the time. Only whole, short, unambiguous sentences match; anything with more to it
/// ("pause and tell me who sings this", "open the file Sam sent") goes to Shua's brain as before.
public enum QuickCommand: Equatable, Sendable {
    case media(String)            // play, pause, toggle, next, previous
    case volume(Int)              // 0…100
    case volumeStep(Int)          // +12 / -12
    case mute
    case timer(seconds: Int, label: String?)
    case cancelTimer
    case open(String)             // app name as said
    case darkMode(Bool?)          // nil = toggle
    case time
    case date
    case undo
    case remind(seconds: Int, text: String)
    case focus(minutes: Int)      // a focus session: timer, soundtrack, your Focus shortcut
    case note(String)             // straight into Notes, with where you were
    case guest(Bool)              // guest mode on/off
    case day                      // the rest of today, as a sheet
    case tips                     // what you can say, as a sheet

    public static func parse(_ raw: String) -> QuickCommand? {
        var s = raw.lowercased()
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "?", with: "").replacingOccurrences(of: "!", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        // Politeness and the wake name don't change the meaning.
        for lead in ["hey shua ", "shua ", "ok ", "okay ", "please ", "can you ", "could you ", "would you "] where s.hasPrefix(lead) { s = String(s.dropFirst(lead.count)) }
        for tail in [" please", " thanks", " thank you", " for me", " shua"] where s.hasSuffix(tail) { s = String(s.dropLast(tail.count)) }
        s = s.trimmingCharacters(in: .whitespaces)
        let words = s.split(separator: " ").map(String.init)
        // "note that the landlord called", "take a note: buy filters": your own words, kept as you said them.
        for lead in ["make a note that ", "make a note ", "take a note that ", "take a note ", "quick note ", "note that ", "note to self ", "note "] where s.replacingOccurrences(of: ":", with: "").hasPrefix(lead) {
            let low = raw.lowercased()
            guard let r = low.range(of: lead.trimmingCharacters(in: .whitespaces)) else { break }
            let said = String(raw[raw.index(raw.startIndex, offsetBy: low.distance(from: low.startIndex, to: r.upperBound))...])
                .trimmingCharacters(in: CharacterSet(charactersIn: " :,.-"))
            return said.count >= 3 ? .note(said) : nil
        }
        // "remind me in 20 minutes to stretch", "remind me to drink water in an hour": a relative time only.
        if s.hasPrefix("remind me ") { return reminder(s) }
        // Short and single: "and", "then", "but" mean there's more to do than one quick thing.
        guard !words.isEmpty, words.count <= 7, !words.contains(where: { ["and", "then", "but", "also", "after", "if", "why", "who", "how"].contains($0) }) else { return nil }

        // "focus", "pomodoro", "focus for 50 minutes", "start a focus session"
        if s.range(of: #"^(start )?(a )?(focus|pomodoro)( session| timer| mode)?( for)?( \d+( minutes?| mins?)?)?$"#, options: .regularExpression) != nil {
            return .focus(minutes: max(1, min(180, number(in: words) ?? 25)))
        }
        switch s {
        case "guest mode", "guest mode on", "turn on guest mode", "start guest mode": return .guest(true)
        case "guest mode off", "turn off guest mode", "end guest mode", "stop guest mode": return .guest(false)
        case "what can i say", "what can you do", "what can i ask", "what can i ask you", "tips", "help": return .tips
        case "my day", "show my day", "what's left today", "what's on today", "rest of my day", "what's next today": return .day
        case "pause", "pause the music", "pause music", "pause it", "stop the music", "stop music", "pause the song": return .media("pause")
        case "play", "resume", "play music", "resume music", "resume the music", "unpause", "play the music", "keep playing": return .media("play")
        case "next", "next song", "next track", "skip", "skip this", "skip song", "skip this song", "skip it", "skip track": return .media("next")
        case "previous", "previous song", "previous track", "last song", "go back a song", "back a song": return .media("previous")
        case "mute", "mute the sound", "mute sound", "mute volume", "mute the volume": return .mute
        case "volume up", "turn it up", "louder", "turn up the volume", "turn the volume up": return .volumeStep(12)
        case "volume down", "turn it down", "quieter", "softer", "turn down the volume", "turn the volume down": return .volumeStep(-12)
        case "cancel the timer", "cancel timer", "stop the timer", "stop timer", "clear the timer": return .cancelTimer
        case "dark mode", "turn on dark mode", "dark mode on", "switch to dark mode": return .darkMode(true)
        case "light mode", "turn off dark mode", "dark mode off", "switch to light mode": return .darkMode(false)
        case "toggle dark mode": return .darkMode(nil)
        case "undo", "undo that", "undo it", "undo what you did", "undo the last thing", "take that back", "put it back", "revert that": return .undo
        case "what time is it", "what's the time", "time", "what is the time": return .time
        case "what's the date", "what is the date", "what's today's date", "what day is it", "what's today": return .date
        default: break
        }

        // "volume 30", "set the volume to 30", "volume to 30 percent"
        if s.contains("volume"), let n = number(in: words), (0...100).contains(n), !s.contains("up"), !s.contains("down") { return .volume(n) }

        // "set a 5 minute timer", "timer for 30 seconds", "10 minute timer for pasta"
        if s.contains("timer"), let seconds = duration(words) {
            var label: String?
            if let r = s.range(of: " for "), !duration(String(s[r.upperBound...]).split(separator: " ").map(String.init)).isSome {
                label = String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces).capitalizedFirst
            }
            return .timer(seconds: seconds, label: label)
        }

        // "open notion", "launch safari", "open up spotify", "switch to xcode"
        for verb in ["open up ", "open ", "launch ", "start ", "switch to ", "go to "] where s.hasPrefix(verb) {
            let name = String(s.dropFirst(verb.count)).trimmingCharacters(in: .whitespaces)
            // "the thing", "it", "that one": too vague to guess an app; Shua asks which.
            let bare = name.replacingOccurrences(of: #"^(the|that|this|my|a)\s+"#, with: "", options: .regularExpression)
            if ["thing", "it", "that", "this", "one", "stuff", "something", "app", "the app", "thing i was using", "that one", "this one"].contains(bare) || ["it", "that", "this"].contains(name) { return nil }
            // A file, a link or a folder is a job for the brain, not an app launch.
            guard !name.isEmpty, name.split(separator: " ").count <= 3, !name.contains("/"), !name.contains("."), !name.contains("file"),
                  !name.contains("folder"), !name.contains("email"), !name.contains("link"), !name.contains("tab"), !name.contains("website") else { return nil }
            return .open(name)
        }
        return nil
    }

    static func reminder(_ s: String) -> QuickCommand? {
        var rest = String(s.dropFirst("remind me ".count))
        let words = rest.split(separator: " ").map(String.init)
        guard words.count <= 12, !words.contains(where: { ["and", "then", "tomorrow", "tonight", "at", "on", "every", "next"].contains($0) }) else { return nil }
        // The "in <duration>" part, wherever it sits.
        guard let r = rest.range(of: #"\bin (an?|half an|\d+|[a-z-]+)( [a-z]+)?( (hour|hours|minute|minutes|min|mins|second|seconds))?\b"#, options: .regularExpression) else { return nil }
        let when = String(rest[r]).split(separator: " ").map(String.init)
        guard let seconds = duration(Array(when.dropFirst())), seconds >= 30 else { return nil }
        rest.removeSubrange(r)
        var text = rest.trimmingCharacters(in: .whitespaces)
        for lead in ["to ", "that "] where text.hasPrefix(lead) { text = String(text.dropFirst(lead.count)) }
        text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return .remind(seconds: seconds, text: text.capitalizedFirst)
    }

    static let numberWords = ["zero": 0, "one": 1, "a": 1, "an": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                              "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "forty-five": 45, "fifty": 50, "sixty": 60, "ninety": 90, "half": 50]

    static func number(in words: [String]) -> Int? {
        for w in words {
            let t = w.replacingOccurrences(of: "%", with: "")
            if let n = Int(t) { return n }
        }
        for w in words where w != "a" && w != "an" { if let n = numberWords[w] { return n } }
        return nil
    }

    /// "5 minute", "30 seconds", "an hour", "half an hour", "1 hour 30 minutes" → seconds.
    static func duration(_ words: [String]) -> Int? {
        let joined = " " + words.joined(separator: " ") + " "
        if joined.contains(" half an hour ") || joined.contains(" half hour ") { return 1800 }
        var total = 0, found = false
        for (i, w) in words.enumerated() {
            let unit: Int?
            switch w {
            case "second", "seconds", "sec", "secs": unit = 1
            case "minute", "minutes", "min", "mins": unit = 60
            case "hour", "hours", "hr", "hrs": unit = 3600
            default: unit = nil
            }
            guard let unit, i > 0 else { continue }
            let prev = words[i - 1]
            guard let n = Int(prev) ?? numberWords[prev] else { continue }
            total += n * unit; found = true
        }
        // "5-minute timer" comes through as one word.
        if !found, let w = words.first(where: { $0.hasSuffix("-minute") || $0.hasSuffix("-second") || $0.hasSuffix("-hour") }) {
            let parts = w.split(separator: "-").map(String.init)
            if let n = Int(parts[0]) ?? numberWords[parts[0]] { total = n * (parts[1] == "hour" ? 3600 : parts[1] == "minute" ? 60 : 1); found = true }
        }
        return found && total > 0 && total <= 24 * 3600 ? total : nil
    }
}

private extension Optional { var isSome: Bool { self != nil } }
private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
