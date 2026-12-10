import Foundation

/// Screen rewind: a short rolling memory of the words that were on screen, so "what was that error ten minutes ago?"
/// has an answer. Text only, never pictures; held in memory only; nothing from private apps or windows; lines that
/// look like secrets are dropped before anything is kept.
public struct Rewind: Sendable {
    public struct Moment: Sendable, Equatable {
        public var from: Date, to: Date
        public var app: String, window: String, text: String
    }

    public private(set) var moments: [Moment] = []
    public var keepMinutes: Double = 30
    public var maxMoments = 90
    public var maxChars = 3500
    public init() {}

    /// Apps whose windows are never read: password managers and keychains, and work apps (work stays out of Shua).
    public static let privateApps: Set<String> = ["1Password", "Passwords", "Keychain Access", "Bitwarden", "LastPass", "Dashlane", "KeePassXC", "Enpass", "Proton Pass",
                                                  "Microsoft Outlook", "Microsoft Teams", "Slack", "Zoom", "zoom.us", "Wallet", "ShuaCrew"]
    private static let privateTitles = ["private browsing", "incognito", "inprivate", "private window", "nectar", "password", "sign in", "log in", "login", "bank", "checkout", "payment"]

    /// May this window's words be kept at all?
    public static func allowed(app: String, window: String, extraPrivate: Set<String> = []) -> Bool {
        if privateApps.contains(app) || extraPrivate.contains(app) { return false }
        let t = window.lowercased()
        return !privateTitles.contains { t.contains($0) }
    }

    /// A line that reads like a key, token, card number or one-time code.
    public static func looksSecret(_ line: String) -> Bool {
        let s = line.trimmingCharacters(in: .whitespaces)
        if s.range(of: #"(?i)\b(password|passcode|secret|api[_ -]?key|token|bearer|authorization|private key|recovery (code|phrase)|verification code|one[- ]time|cvv|cvc)\b"#, options: .regularExpression) != nil { return true }
        if s.range(of: #"\b(sk|pk|ghp|gho|xox[abp]|AKIA|eyJ)[A-Za-z0-9_\-]{12,}"#, options: .regularExpression) != nil { return true }
        if s.range(of: #"\b(?:\d[ -]?){13,19}\b"#, options: .regularExpression) != nil { return true } // card-length runs of digits
        if s.range(of: #"-----BEGIN [A-Z ]+-----"#, options: .regularExpression) != nil { return true }
        // A long unbroken run mixing letters and digits: almost always a credential or a hash.
        for word in s.split(separator: " ") where word.count >= 28 {
            let letters = word.contains { $0.isLetter }, digits = word.contains { $0.isNumber }
            if letters && digits && !word.contains("/") && !word.contains(".") { return true }
        }
        return false
    }

    /// What's kept of a screen's words: secrets and one-character noise out, capped in length.
    public static func clean(_ text: String, maxChars: Int = 3500) -> String {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 1 && !looksSecret($0) }
        return String(lines.joined(separator: "\n").prefix(maxChars))
    }

    /// Adds what was just on screen. The same window showing much the same words only stretches the last moment.
    public mutating func add(app: String, window: String, text raw: String, at now: Date, extraPrivate: Set<String> = []) {
        prune(now)
        guard Self.allowed(app: app, window: window, extraPrivate: extraPrivate) else { return }
        let text = Self.clean(raw, maxChars: maxChars)
        guard text.count >= 12 else { return }
        if var last = moments.last, last.app == app, last.window == window, Self.alike(last.text, text) {
            last.to = now; last.text = text
            moments[moments.count - 1] = last
            return
        }
        moments.append(Moment(from: now, to: now, app: app, window: window, text: text))
        if moments.count > maxMoments { moments.removeFirst(moments.count - maxMoments) }
    }

    public mutating func prune(_ now: Date) { moments.removeAll { now.timeIntervalSince($0.to) > keepMinutes * 60 } }
    public mutating func forget() { moments = [] }

    static func alike(_ a: String, _ b: String) -> Bool {
        let x = Set(a.split(separator: "\n")), y = Set(b.split(separator: "\n"))
        guard !x.isEmpty, !y.isEmpty else { return false }
        return Double(x.intersection(y).count) / Double(max(x.count, y.count)) >= 0.8
    }

    /// Moments matching the words asked for (all of them, any order), newest first; with no words, the latest ones.
    /// `minutes`: only that far back. Each comes with the lines that matched, not the whole screen.
    public func search(_ query: String, minutes: Double? = nil, now: Date, limit: Int = 5) -> [(moment: Moment, lines: [String])] {
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 1 }
        let reach = min(minutes ?? keepMinutes, keepMinutes) * 60
        let pool = moments.filter { now.timeIntervalSince($0.to) <= reach }
        var out: [(Moment, [String])] = []
        for m in pool.reversed() {
            let all = m.text.split(separator: "\n").map(String.init)
            if words.isEmpty { out.append((m, Array(all.prefix(12)))); if out.count >= limit { break }; continue }
            let hay = (m.app + " " + m.window + "\n" + m.text).lowercased()
            guard words.allSatisfy({ hay.contains($0) }) else { continue }
            var hits: [String] = []
            for (i, line) in all.enumerated() where words.contains(where: { line.lowercased().contains($0) }) {
                // A line of context on each side: an error is rarely one line.
                for j in max(0, i - 1)...min(all.count - 1, i + 1) where !hits.contains(all[j]) { hits.append(all[j]) }
                if hits.count >= 14 { break }
            }
            out.append((m, hits.isEmpty ? Array(all.prefix(6)) : hits))
            if out.count >= limit { break }
        }
        return out.map { (moment: $0.0, lines: $0.1) }
    }
}
