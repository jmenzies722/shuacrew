import Foundation

/// When a spoken turn ends (owner, 2026-12-16: "build all three", after Freefall's "the agent starts as soon as the
/// request is complete"). Without a verdict the turn ends after 1.1 s of quiet once words were heard (longer while
/// your voice is still audible). The brain's fast judge reads the words at each short pause: "done" ends the turn
/// after just over half a second of quiet, "more" ("open Safari and…") waits up to 2.4 s so you aren't cut off.
public enum EndOfTurn {
    public enum Verdict: String, Sendable { case done, more }

    /// Ask the judge once the words have stood still this long.
    public static let askAfter: TimeInterval = 0.2
    /// A finished request ends after this much quiet.
    public static let doneQuiet: TimeInterval = 0.55
    /// No verdict: the old rule.
    public static let plainQuiet: TimeInterval = 1.1
    /// Your voice is still there: hold the turn open this long at most.
    public static let voicedQuiet: TimeInterval = 2.6
    /// "More is coming": wait this long before giving up.
    public static let moreQuiet: TimeInterval = 2.4

    /// `quiet`: seconds since the words last changed; `voiced`: your voice was audible in the last 0.6 s.
    public static func finish(quiet: TimeInterval, voiced: Bool, hasWords: Bool, verdict: Verdict?, patience: TimeInterval) -> Bool {
        guard hasWords else { return quiet > patience }
        let plain = quiet > plainQuiet && (!voiced || quiet > voicedQuiet)
        switch verdict {
        case .done?: return (quiet > doneQuiet && !voiced) || plain
        case .more?: return quiet > moreQuiet
        case nil: return plain
        }
    }
}
