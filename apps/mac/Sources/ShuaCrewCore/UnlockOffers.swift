import Foundation

/// The one useful thing Shua offers when you come back to the Mac. At most one, at most twice a day, only after a
/// real break, and never on top of the morning brief. Everything it's chosen from is already on this Mac.
public struct UnlockOffer: Equatable, Sendable {
    public enum Kind: String, Sendable { case reminder, meeting, task, resume }
    public var kind: Kind
    public var title: String
    public var detail: String
    /// The button, and what tapping it asks Shua.
    public var action: String
    public var ask: String
    public var symbol: String
    /// For a resume offer: the app and window you were in (Shua brings them back itself, no question asked).
    public var app: String = ""
    public var window: String = ""
}

public enum UnlockOffers {
    public struct Input: Sendable {
        public var now: Date
        /// How long the Mac was locked or asleep.
        public var awayMinutes: Double
        public var shownToday: Int
        public var lastShown: Date?
        /// The morning brief is about to play on this unlock.
        public var briefing: Bool
        public var reminder: (text: String, at: Date)?
        public var meeting: (title: String, when: Date)?
        /// Minutes before a meeting when Shua already gives its own heads-up.
        public var meetingLead: Double
        public var interruptedTask: String?
        public var lastWork: (app: String, window: String, minutes: Int)?
        public init(now: Date, awayMinutes: Double, shownToday: Int, lastShown: Date? = nil, briefing: Bool = false, reminder: (text: String, at: Date)? = nil,
                    meeting: (title: String, when: Date)? = nil, meetingLead: Double = 5, interruptedTask: String? = nil, lastWork: (app: String, window: String, minutes: Int)? = nil) {
            self.now = now; self.awayMinutes = awayMinutes; self.shownToday = shownToday; self.lastShown = lastShown; self.briefing = briefing
            self.reminder = reminder; self.meeting = meeting; self.meetingLead = meetingLead; self.interruptedTask = interruptedTask; self.lastWork = lastWork
        }
    }

    public static let perDay = 2
    public static let minAwayMinutes = 10.0
    public static let minGapMinutes = 90.0
    /// Apps that aren't "work you were in the middle of".
    static let passive: Set<String> = ["Finder", "loginwindow", "ShuaCrew", "Music", "Spotify", "TV", "System Settings", "Photos", "Messages", "FaceTime", "Clock", "Calculator"]

    public static func pick(_ i: Input) -> UnlockOffer? {
        guard !i.briefing, i.shownToday < perDay, i.awayMinutes >= minAwayMinutes else { return nil }
        if let last = i.lastShown, i.now.timeIntervalSince(last) < minGapMinutes * 60 { return nil }
        let time: (Date) -> String = { d in
            let f = DateFormatter(); f.dateStyle = .none; f.timeStyle = .short
            return f.string(from: d)
        }
        // Something due in the next hour comes first.
        if let r = i.reminder {
            let left = r.at.timeIntervalSince(i.now)
            if left > 60, left <= 3600 {
                return UnlockOffer(kind: .reminder, title: r.text, detail: "Due at \(time(r.at))", action: "Do it now", ask: "Help me with this now: \(r.text)", symbol: "bell.fill")
            }
        }
        // A meeting soon, but not so soon that the regular heads-up already covers it.
        if let m = i.meeting {
            let mins = m.when.timeIntervalSince(i.now) / 60
            if mins > i.meetingLead + 2, mins <= 60 {
                return UnlockOffer(kind: .meeting, title: m.title, detail: "In \(Int(mins.rounded())) min, at \(time(m.when))", action: "Prep me", ask: "Prep me for my next meeting, \(m.title): what I need to know and anything I should have ready.", symbol: "calendar")
            }
        }
        if let t = i.interruptedTask, !t.isEmpty {
            return UnlockOffer(kind: .task, title: t, detail: "Stopped part-way", action: "Resume", ask: "Resume the background task \(t).", symbol: "arrow.clockwise")
        }
        if let w = i.lastWork, w.minutes >= 10, !passive.contains(w.app) {
            let what = w.window.isEmpty ? w.app : "\(w.window)"
            return UnlockOffer(kind: .resume, title: String(what.prefix(60)), detail: "You were in \(w.app) for \(w.minutes) min", action: "Pick up", ask: "Help me pick up where I left off in \(w.app)\(w.window.isEmpty ? "" : " (\(w.window))"): remind me what I was doing and the next step.", symbol: "arrow.uturn.backward", app: w.app, window: w.window)
        }
        return nil
    }
}
