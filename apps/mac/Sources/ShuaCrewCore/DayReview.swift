import Foundation

/// Shua's day in review: how long you were at the Mac today and in which apps, counted on this Mac only (app names
/// and minutes, never window titles or content), shown as one evening card.
public struct DayTally: Codable, Equatable, Sendable {
    public var day: String
    public var seconds: [String: Double] = [:]
    public var shown = false
    /// Calls and quick notes today (optional so an older day.json still reads).
    public var meetings: Int?
    public var notes: Int?
    public init(day: String) { self.day = day }

    /// Adds time in an app; a new day starts a new tally.
    public mutating func add(app: String, seconds s: Double, day today: String) {
        if day != today { self = DayTally(day: today) }
        seconds[app, default: 0] += s
    }
    public var total: Double { seconds.values.reduce(0, +) }
    /// Apps by time, most first (ties by name, so the card never reshuffles).
    public var top: [(app: String, seconds: Double)] { seconds.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { (app: $0.key, seconds: $0.value) } }
}

public enum DayReview {
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func clock(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    /// The evening card is due once a day, from 18:30 until 23:00, and only after a real day at the Mac.
    public static func due(hour: Int, minute: Int, tally: DayTally, today: String) -> Bool {
        guard tally.day == today, !tally.shown, tally.total >= 30 * 60 else { return false }
        let t = hour * 60 + minute
        return t >= 18 * 60 + 30 && t < 23 * 60
    }

    /// The card's rows (title, detail, symbol), top first.
    static func count(_ n: Int?, _ word: String) -> String? { (n ?? 0) > 0 ? "\(n!) \(word)\(n == 1 ? "" : "s")" : nil }
    public static func rows(_ tally: DayTally, asks: Int, tomorrow: String?, streak: Int = 0, trophies: [String] = []) -> [(title: String, detail: String, symbol: String)] {
        let top = tally.top
        var rows: [(String, String, String)] = [("\(clock(tally.total)) at the Mac", ([top.first.map { "Most of it in \($0.app)" }] + [count(tally.meetings, "call"), count(tally.notes, "note")]).compactMap { $0 }.joined(separator: " · "), "desktopcomputer")]
        // Six rows fit the sheet with its buttons: a streak or a trophy takes the place of the third and second app.
        for t in top.prefix(max(1, 3 - (streak >= 2 ? 1 : 0) - (trophies.isEmpty ? 0 : 1))) where t.seconds >= 60 {
            rows.append((t.app, "\(clock(t.seconds)) · \(Int((t.seconds / max(tally.total, 1) * 100).rounded()))% of your day", "app.fill"))
        }
        if asks > 0 { rows.append(("Shua helped \(asks) time\(asks == 1 ? "" : "s")", "Questions answered and things done for you", "sparkles")) }
        if streak >= 2 { rows.append(("\(streak) days in a row", "Your streak with Shua", "flame.fill")) }
        if !trophies.isEmpty { rows.append((trophies.count == 1 ? "New trophy: \(trophies[0])" : "\(trophies.count) new trophies", trophies.count == 1 ? "Earned today" : trophies.joined(separator: ", "), "trophy.fill")) }
        rows.append(("Tomorrow", tomorrow?.isEmpty == false ? tomorrow! : "Nothing due yet. Enjoy your evening.", "sunrise.fill"))
        return rows.map { (title: $0.0, detail: $0.1, symbol: $0.2) }
    }
}
