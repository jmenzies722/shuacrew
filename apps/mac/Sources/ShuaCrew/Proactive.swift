import ShuaCrewCore
import AppKit
import Foundation

/// Shua speaking first: reminders you (or Shua) set, a heads-up before meetings, and a morning brief the first time
/// you unlock the Mac each morning. Reminders live in ~/.shuacrew/reminders.json (0600) so they survive restarts.
@MainActor
final class Proactive {
    struct Reminder: Codable, Equatable { var id: String; var at: Date; var text: String }

    static let file = NSHomeDirectory() + "/.shuacrew/reminders.json"
    /// Show (and maybe say) something unprompted: the line to say, and optional longer text for the notch.
    var nudge: (String, String?) -> Void = { _, _ in }
    /// Ask Shua for the morning brief.
    var brief: () -> Void = {}
    /// The Mac is locked right now (coach nudges wait for you to be there).
    var isLocked: () -> Bool = { false }
    private(set) var reminders: [Reminder] = []
    private var alerted = Set<String>()
    private var timer: Timer?

    func start() {
        load()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        tick()
    }

    func add(_ text: String, at: Date) -> String {
        let r = Reminder(id: UUID().uuidString, at: at, text: text)
        reminders.append(r)
        reminders.sort { $0.at < $1.at }
        save()
        return "Reminder set for \(Self.when(at))."
    }

    /// Remove reminders whose text contains `text` (the scorecard tidies up after itself). Returns how many went.
    @discardableResult func remove(containing text: String) -> Int {
        let before = reminders.count
        reminders.removeAll { $0.text.localizedCaseInsensitiveContains(text) }
        if reminders.count != before { save() }
        return before - reminders.count
    }

    static func when(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(date) ? "h:mm a" : "EEEE h:mm a"
        return f.string(from: date)
    }

    func tick() {
        let now = Date()
        let due = reminders.filter { $0.at <= now }
        if !due.isEmpty {
            reminders.removeAll { $0.at <= now }
            save()
            // A reminder more than a day late (the Mac was off) still shows, but says so.
            for r in due { nudge(now.timeIntervalSince(r.at) > 3600 ? "Earlier reminder: \(r.text)" : "Reminder: \(r.text)", nil) }
        }
        coach(now)
        review(now)
        nightShift(now)
        if Prefs.shared.meetingAlerts, let next = NextEvent.read() {
            let lead = Double(Prefs.shared.meetingLead) * 60
            let left = next.when.timeIntervalSince(now)
            let key = "\(next.title)@\(next.when.timeIntervalSince1970)"
            if left > 0, left <= lead + 10, !alerted.contains(key) {
                alerted.insert(key)
                let minutes = max(1, Int((left / 60).rounded()))
                nudge("\(next.title) starts in \(minutes) minute\(minutes == 1 ? "" : "s").", nil)
            }
        }
    }

    /// The overnight shift: tell the brain when the Mac has been locked ten minutes at night (it decides whether to
    /// run), and in the morning show what it did, at a quiet moment.
    var night: () -> Void = {}
    var nightSheet: () async -> AnswerCard? = { nil }
    var nightShown: () -> Void = {}
    private var lockedSince: Date?
    private var lastNightPing = Date.distantPast
    private var pendingNight: AnswerCard?

    private func nightShift(_ now: Date) {
        if isLocked() {
            lockedSince = lockedSince ?? now
            let hour = Calendar.current.component(.hour, from: now)
            if hour >= 23 || hour < 6, now.timeIntervalSince(lockedSince ?? now) >= 600, now.timeIntervalSince(lastNightPing) >= 600 { lastNightPing = now; night() }
            return
        }
        lockedSince = nil
        if let card = pendingNight, showSheet(card) { pendingNight = nil; nightShown(); Log.line("night shift: morning sheet shown") }
    }

    /// Shows a sheet under the notch if this is a good moment; false means "not now, try again shortly".
    var showSheet: (AnswerCard) -> Bool = { _ in false }

    /// The evening review: once, after 18:30, when you've had a real day at the Mac and aren't in the middle of something.
    private func review(_ now: Date) {
        guard Prefs.shared.dayReview, !isLocked() else { return }
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        guard DayReview.due(hour: c.hour ?? 0, minute: c.minute ?? 0, tally: DayLog.shared.tally, today: DayReview.day(now)) else { return }
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
        let first = reminders.filter { Calendar.current.isDate($0.at, inSameDayAs: tomorrow) }.min { $0.at < $1.at }
        let asks = ChatHistory.shared.items.filter { Calendar.current.isDateInToday($0.date) && !$0.asked.isEmpty }.count
        guard let card = DayLog.shared.card(asks: asks, tomorrow: first.map { "\($0.text) at \(Self.when($0.at).replacingOccurrences(of: "Tomorrow ", with: ""))" }, streak: Prefs.shared.trophies ? TrophyCase.shared.streak : 0, trophies: Prefs.shared.trophies ? TrophyCase.shared.wonToday.map(\.title) : []), showSheet(card) else { return }
        DayLog.shared.markShown()
        Log.line("day in review shown: \(DayReview.clock(DayLog.shared.tally.total)) across \(DayLog.shared.tally.seconds.count) apps")
    }

    /// Coach nudges, only once you're learning something with Shua: a daily drill in the evening, and on Sunday
    /// afternoon an offer of the weekly learning report. Each at most once a day, and only while you're at the Mac.
    private func coach(_ now: Date) {
        guard Prefs.shared.coachNudges, !isLocked(), FileManager.default.fileExists(atPath: NSHomeDirectory() + "/.shuacrew/learning.json") else { return }
        let cal = Calendar.current, hour = cal.component(.hour, from: now)
        let today = ISO8601DateFormatter.string(from: now, timeZone: .current, formatOptions: [.withFullDate])
        let d = UserDefaults.standard
        if cal.component(.weekday, from: now) == 1, (17..<21).contains(hour), d.string(forKey: "shua.lastWeekly") != today {
            d.set(today, forKey: "shua.lastWeekly")
            nudge("Want your weekly learning report? Say “weekly report”.", nil)
            return
        }
        if (18..<22).contains(hour), d.string(forKey: "shua.lastDrill") != today {
            d.set(today, forKey: "shua.lastDrill")
            nudge("Time for today's 10-minute drill. Say “drill me” when you're ready.", nil)
        }
    }

    /// Show the one offer for this unlock in the notch.
    var offer: (UnlockOffer) -> Void = { _ in }
    /// When the Mac was last locked (or this launch, for a login).
    var awaySince = Date()

    /// The one useful thing for this unlock or login, if any: chosen on the Mac from what's already here (reminders,
    /// the next meeting, an interrupted task, the app you were working in), counted against two a day.
    func offerOnUnlock(briefing: Bool, afterLogin: Bool = false) {
        guard Prefs.shared.unlockOffer, !isLocked() else { return }
        let d = UserDefaults.standard, now = Date()
        let today = ISO8601DateFormatter.string(from: now, timeZone: .current, formatOptions: [.withFullDate])
        let shown = d.string(forKey: "shua.offerDay") == today ? d.integer(forKey: "shua.offerCount") : 0
        let next = reminders.filter { $0.at > now }.min { $0.at < $1.at }
        var task: String?
        if let data = FileManager.default.contents(atPath: NSHomeDirectory() + "/.shuacrew/tasks.json"),
           let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            task = list.last { $0["state"] as? String == "interrupted" }?["title"] as? String
        }
        let input = UnlockOffers.Input(now: now, awayMinutes: afterLogin ? 60 : now.timeIntervalSince(awaySince) / 60, shownToday: shown,
                                       lastShown: d.object(forKey: "shua.offerAt") as? Date, briefing: briefing,
                                       reminder: next.map { ($0.text, $0.at) }, meeting: Prefs.shared.meetingAlerts ? NextEvent.read() : nil,
                                       meetingLead: Double(Prefs.shared.meetingLead), interruptedTask: task, lastWork: Activity.shared.lastWork())
        guard let pick = UnlockOffers.pick(input) else { return }
        d.set(today, forKey: "shua.offerDay"); d.set(shown + 1, forKey: "shua.offerCount"); d.set(now, forKey: "shua.offerAt")
        Log.line("offer on unlock: \(pick.kind.rawValue) (\(shown + 1) of \(UnlockOffers.perDay) today)")
        offer(pick)
    }

    /// The Mac was just unlocked: the first time each morning, Shua briefs you.
    func unlocked() {
        if (5..<13).contains(Calendar.current.component(.hour, from: Date())) {
            Task { @MainActor [weak self] in if let card = await self?.nightSheet() { self?.pendingNight = card } }
        }
        let briefing = willBrief()
        offerOnUnlock(briefing: briefing)
        guard briefing else { return }
        runBrief()
    }

    private func willBrief() -> Bool {
        guard Prefs.shared.morningBrief else { return false }
        let hour = Calendar.current.component(.hour, from: Date())
        guard (5..<12).contains(hour) else { return false }
        let today = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        return UserDefaults.standard.string(forKey: "shua.lastBrief") != today
    }

    private func runBrief() {
        guard Prefs.shared.morningBrief else { return }
        let hour = Calendar.current.component(.hour, from: Date())
        guard (5..<12).contains(hour) else { return }
        let today = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        guard UserDefaults.standard.string(forKey: "shua.lastBrief") != today else { return }
        UserDefaults.standard.set(today, forKey: "shua.lastBrief")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.brief() }
    }

    private func load() {
        guard let data = FileManager.default.contents(atPath: Self.file) else { return }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        reminders = (try? d.decode([Reminder].self, from: data)) ?? []
    }

    private func save() {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        guard let data = try? e.encode(reminders) else { return }
        FileManager.default.createFile(atPath: Self.file, contents: data, attributes: [.posixPermissions: 0o600])
    }
}
