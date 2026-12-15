import Foundation

/// Small glances in the notch: the pure rules behind them.
public enum Glance {
    /// The low-battery line worth showing: when the level has just fallen to 20% or 10% on battery.
    public static func batteryAlert(percent: Int, charging: Bool, last: Int?) -> Int? {
        guard !charging, let last else { return nil }
        for t in [10, 20] where percent <= t && last > t { return t }
        return nil
    }

    /// "L 80% · R 85% · Case 60%" for the headphones named `name`, from `system_profiler SPBluetoothDataType -json`.
    public static func pods(json: Data, named name: String) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: json) else { return nil }
        func find(_ o: Any) -> [String: Any]? {
            if let d = o as? [String: Any] {
                if let hit = d[name] as? [String: Any], hit.keys.contains(where: { $0.hasPrefix("device_batteryLevel") }) { return hit }
                for v in d.values { if let f = find(v) { return f } }
            } else if let a = o as? [Any] { for v in a { if let f = find(v) { return f } } }
            return nil
        }
        guard let d = find(root) else { return nil }
        let parts = [("L", "device_batteryLevelLeft"), ("R", "device_batteryLevelRight"), ("Case", "device_batteryLevelCase"), ("", "device_batteryLevelMain")]
            .compactMap { label, key in (d[key] as? String).map { label.isEmpty ? $0 : "\(label) \($0)" } }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The chance of rain in the hour of `at`, from Open-Meteo's hourly arrays ("2026-12-10T15:00").
    public static func rain(times: [String], chances: [Int], at: Date, calendar: Calendar = .current) -> Int? {
        let c = calendar.dateComponents([.year, .month, .day, .hour], from: at)
        let key = String(format: "%04d-%02d-%02dT%02d:00", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0)
        guard let i = times.firstIndex(of: key), i < chances.count else { return nil }
        return chances[i]
    }
    public static func rainLine(chance: Int, event: String) -> String? { chance >= 50 ? "\(chance)% chance of rain around \(event)" : nil }

    /// What to ask Shua about something copied on the iPhone.
    public static func handoffAsk(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.split(whereSeparator: \.isWhitespace).count == 1, t.lowercased().hasPrefix("http") { return "I copied this link on my iPhone. Read it and give me the short version: \(t)" }
        return "I copied this on my iPhone. Say what it is in a line and offer the most useful thing to do with it:\n\n\(t.prefix(2000))"
    }
}

/// Meeting mode: a call has started when a call app holds the microphone for two looks in a row, and ended when it
/// has let go for two.
public struct MeetingMode: Sendable {
    public enum Event: Equatable, Sendable { case started, ended(minutes: Int) }
    public private(set) var since: Date?
    private var streak = 0
    public init() {}
    public var on: Bool { since != nil }
    public mutating func tick(inCall: Bool, now: Date) -> Event? {
        if inCall == on { streak = 0; return nil }
        streak += 1
        guard streak >= 2 else { return nil }
        streak = 0
        if inCall { since = now; return .started }
        let minutes = Int(now.timeIntervalSince(since ?? now) / 60)
        since = nil
        return .ended(minutes: minutes)
    }
}

/// The week in review: what each day kept, and the Sunday card's rows.
public enum WeekWrap {
    public struct Day: Codable, Equatable, Sendable {
        public var date: String
        public var seconds: [String: Double]
        public var asks: Int
        public var songs: [String]
        public init(date: String, seconds: [String: Double] = [:], asks: Int = 0, songs: [String] = []) { self.date = date; self.seconds = seconds; self.asks = asks; self.songs = songs }
    }

    /// Sunday from 17:00, once.
    public static func due(weekday: Int, hour: Int, shown: String, today: String) -> Bool { weekday == 1 && hour >= 17 && shown != today }

    public static func rows(_ days: [Day], streak: Int) -> [(title: String, detail: String, symbol: String)] {
        var apps: [String: Double] = [:], artists: [String: Int] = [:]
        for d in days {
            for (a, s) in d.seconds { apps[a, default: 0] += s }
            for s in d.songs { artists[s.components(separatedBy: " — ").last ?? s, default: 0] += 1 }
        }
        let total = apps.values.reduce(0, +)
        guard total >= 600 else { return [] }
        var rows: [(String, String, String)] = [("\(DayReview.clock(total)) at the Mac", "Across \(days.filter { !$0.seconds.isEmpty }.count) day\(days.count == 1 ? "" : "s")", "desktopcomputer")]
        for (name, s) in apps.sorted(by: { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }).prefix(2) {
            rows.append((name, "\(DayReview.clock(s)) · \(Int((s / total * 100).rounded()))% of your week", "app.fill"))
        }
        let asks = days.reduce(0) { $0 + $1.asks }
        if asks > 0 { rows.append(("Shua helped \(asks) time\(asks == 1 ? "" : "s")", "Questions answered and things done for you", "sparkles")) }
        let songs = days.reduce(0) { $0 + $1.songs.count }
        if songs > 0, let top = artists.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }) {
            rows.append(("\(songs) song\(songs == 1 ? "" : "s")", "Most played: \(top.key)", "music.note"))
        }
        if streak >= 2 { rows.append(("\(streak) days in a row", "Your streak with Shua", "flame.fill")) }
        return rows
    }
}

/// Things worth knowing you can say: one list for the notch's "what can I say" sheet and the app's Home.
public enum Tips {
    public static let all: [(say: String, does: String, symbol: String)] = [
        ("Reply to my last email for me", "Shua drives Mail while you watch; Send waits for your yes", "cursorarrow.motionlines"),
        ("Show me where the export button is", "Circles it on your screen; nothing is clicked", "pencil.and.outline"),
        ("My day", "The rest of today's calendar, as a sheet", "calendar"),
        ("Note that the landlord called", "Straight into Notes, with the app you were in", "note.text"),
        ("Focus for 25 minutes", "A timer, and deep-work music if nothing is playing", "timer"),
        ("Tidy my desk", "Arranges your windows; \"put it back\" undoes it", "rectangle.3.group"),
        ("Put yourself on the right", "ShuaCrew beside the app you're in", "rectangle.righthalf.inset.filled"),
        ("Guest mode", "Nothing seen, remembered or saved until you turn it off", "person.fill.questionmark"),
        ("Undo that", "Reverses the last thing Shua did", "arrow.uturn.backward"),
        ("Check my other account's Notion", "Looks things up through your other Claude accounts", "person.2.fill"),
        ("Think hard about this plan", "Auto mode gives hard asks more thought", "brain"),
        ("…say a change while Shua works", "It adjusts the job; \"stop\" ends it", "arrow.triangle.turn.up.right.diamond.fill"),
    ]
    /// Chips for the empty notch: the two everyday ones, then four that change with the day so the rest get seen.
    public static func chips(day: Int) -> [(symbol: String, text: String)] {
        let fixed: [(String, String)] = [("eye", "What's on my screen?"), ("calendar", "My day")]
        let pool: [(String, String)] = [("music.note", "Play something chill"), ("timer", "Focus for 25 minutes"), ("rectangle.3.group", "Tidy my desk"),
                                        ("folder", "Tidy my Downloads"), ("moon", "Dark mode on"), ("doc.text.magnifyingglass", "Summarize this page"),
                                        ("questionmark.circle", "What can I say?"), ("sun.max", "Brief me")]
        let start = ((day % pool.count) + pool.count) % pool.count
        return (fixed + (0..<4).map { pool[(start + $0 * 3) % pool.count] }).map { (symbol: $0.0, text: $0.1) }
    }
}

/// Evens out how loud a microphone is: a quiet mic (AirPods, a soft voice) fills the wave as well as a loud one.
/// The loudest recent level is the top of the scale; it decays slowly so one cough doesn't flatten what follows.
public struct WaveGain: Sendable {
    public private(set) var peak: Float = 0.06
    public init() {}
    public mutating func apply(_ level: Float) -> Float {
        let l = max(0, level)
        peak = max(l, peak * 0.992, 0.05)
        // Room noise stays flat instead of being stretched into a wave.
        return l < 0.012 ? 0 : min(1, l / peak)
    }
}

public enum QuickNoteText {
    /// The note as Notes wants it: the words, then where you were when you said them.
    public static func html(_ text: String, app: String, window: String, when: String) -> String {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = t.split(separator: "\n").first.map(String.init) ?? t
        let from = [app, window].filter { !$0.isEmpty }.joined(separator: " — ")
        return "<div><b>\(esc(String(title.prefix(80))))</b></div><div>\(esc(t))</div><div><br></div><div><i>\(esc(when))\(from.isEmpty ? "" : " · in \(esc(from))")</i></div>"
    }
}
