import AppKit
import ShuaCrewCore

/// Counts today's time per app for the evening review. App names and seconds only (no window titles, no content),
/// in ~/.shuacrew/day.json (0600), only while you're actually at the Mac, and never shared: the card is drawn here.
@MainActor
final class DayLog {
    static let shared = DayLog()
    static let file = NSHomeDirectory() + "/.shuacrew/day.json"
    private(set) var tally = DayTally(day: DayReview.day(Date()))
    private var timer: Timer?
    private var unsaved = 0
    var isLocked: () -> Bool = { false }

    func start() {
        if let d = FileManager.default.contents(atPath: Self.file), let t = try? JSONDecoder().decode(DayTally.self, from: d), t.day == DayReview.day(Date()) { tally = t }
        let t = Timer(timeInterval: 15, repeats: true) { [weak self] _ in Task { @MainActor in self?.sample() } }
        t.tolerance = 3
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func sample() {
        guard Prefs.shared.dayReview, !isLocked(), let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier, let name = front.localizedName else { return }
        // Away from the keyboard and pointer for two minutes: that isn't time at the Mac.
        let idle = min(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved), CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown))
        guard idle < 120 else { return }
        tally.add(app: name, seconds: 15, day: DayReview.day(Date()))
        unsaved += 1
        if unsaved >= 8 { save() }
    }

    /// A call that ended or a quick note saved: both show on the evening card.
    func count(meeting: Bool) {
        guard Prefs.shared.dayReview, !Guest.on, ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil else { return }
        let today = DayReview.day(Date())
        if tally.day != today { tally = DayTally(day: today) }
        if meeting { tally.meetings = (tally.meetings ?? 0) + 1 } else { tally.notes = (tally.notes ?? 0) + 1 }
        save()
    }

    func save() {
        unsaved = 0
        guard let d = try? JSONEncoder().encode(tally) else { return }
        FileManager.default.createFile(atPath: Self.file, contents: d, attributes: [.posixPermissions: 0o600])
    }

    func markShown() { tally.shown = true; save() }

    /// The evening card, from today's tally (or the one handed in, for snapshots).
    func card(_ t: DayTally? = nil, asks: Int, tomorrow: String?, streak: Int = 0, trophies: [String] = []) -> AnswerCard? {
        let f = DateFormatter(); f.dateFormat = "EEEE, d MMMM"
        let rows = DayReview.rows(t ?? tally, asks: asks, tomorrow: tomorrow, streak: streak, trophies: trophies)
        return AnswerCard(["kind": "brief", "title": "Your day", "subtitle": f.string(from: Date()),
                           "items": rows.map { ["title": $0.title, "detail": $0.detail, "symbol": $0.symbol] }])
    }
}
