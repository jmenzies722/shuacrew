import Foundation
import ShuaCrewCore

/// Streaks and trophies: the days you used Shua and what that has earned, in ~/.shuacrew/streaks.json (0600).
/// Counted on this Mac from things already here (asks, taught skills, the night queue); nothing is sent anywhere.
@MainActor
final class TrophyCase {
    static let shared = TrophyCase()
    static let file = NSHomeDirectory() + "/.shuacrew/streaks.json"
    private(set) var streaks = Streaks()
    /// Trophies won today, for the evening card.
    private(set) var wonToday: [Trophy] = []
    private var wonDay = ""
    var onWin: (Trophy) -> Void = { _ in }

    func load() {
        if let d = FileManager.default.contents(atPath: Self.file), let s = try? JSONDecoder().decode(Streaks.self, from: d) { streaks = s }
    }

    private func save() {
        guard let d = try? JSONEncoder().encode(streaks) else { return }
        FileManager.default.createFile(atPath: Self.file, contents: d, attributes: [.posixPermissions: 0o600])
    }

    private static func count(_ name: String, _ read: (Any) -> Int) -> Int {
        guard let d = FileManager.default.contents(atPath: NSHomeDirectory() + "/.shuacrew/" + name), let o = try? JSONSerialization.jsonObject(with: d) else { return 0 }
        return read(o)
    }

    var streak: Int { streaks.current(today: DayReview.day(Date())) }

    var earned: [Trophy] {
        Trophy.earned(best: streaks.best, days: streaks.days.count, asks: streaks.asks,
                      skills: Self.count("skills.json") { ($0 as? [Any])?.count ?? 0 },
                      drills: 0,
                      nights: Self.count("night.json") { (($0 as? [String: Any])?["lastRun"] as? String) == nil ? 0 : 1 })
    }

    /// An answer landed: count it, mark today, and see whether that earned anything new.
    func asked() {
        guard Prefs.shared.trophies else { return }
        let today = DayReview.day(Date())
        streaks.asks += 1
        streaks.mark(today)
        if wonDay != today { wonDay = today; wonToday = [] }
        for t in earned where !streaks.won.contains(t.id) {
            streaks.won.append(t.id)
            wonToday.append(t)
            Log.line("trophy: \(t.id)")
            onWin(t)
        }
        save()
    }
}
