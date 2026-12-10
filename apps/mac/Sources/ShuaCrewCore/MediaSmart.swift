import Foundation

/// The player's smarter controls: what the skip buttons do for this kind of audio, how repeat cycles, and the
/// sleep timer.
public enum MediaSmart {
    /// Long audio (a podcast, a mix, an audiobook) skips by seconds; songs skip by track.
    public enum Skip: Equatable, Sendable { case tracks, seconds(back: Double, forward: Double) }
    public static func skip(duration: Double) -> Skip { duration >= 15 * 60 ? .seconds(back: 15, forward: 30) : .tracks }

    /// Where a seconds-skip lands, kept inside the track.
    public static func jump(from elapsed: Double, by delta: Double, duration: Double) -> Double { max(0, min(max(0, duration - 1), elapsed + delta)) }

    public static func nextRepeat(_ mode: String) -> String { mode == "off" ? "all" : mode == "all" ? "one" : "off" }
    public static func repeatSymbol(_ mode: String) -> String { mode == "one" ? "repeat.1" : "repeat" }

    public enum Sleep: Equatable, Sendable, Hashable { case minutes(Int), endOfSong }
    /// Seconds until the music stops, or nil when it can't be known (end of a song with no length).
    public static func sleepSeconds(_ choice: Sleep, remaining: Double?) -> Double? {
        switch choice {
        case .minutes(let m): return Double(max(1, m)) * 60
        case .endOfSong: return remaining.flatMap { $0 > 0 ? $0 + 0.4 : nil }
        }
    }
    /// "12 min", "45 s": what's left on the sleep timer, short enough for a button.
    public static func left(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.up)))
        return s >= 90 ? "\(Int((Double(s) / 60).rounded())) min" : "\(s) s"
    }
    /// Shuffle and repeat as the player reports them ("true,all", "false,off"; Spotify says "true,true").
    public static func modes(_ raw: String) -> (shuffle: Bool, repeatMode: String) {
        let p = raw.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let r = p.count > 1 ? p[1] : "off"
        return (p.first == "true", r == "true" ? "all" : ["one", "all"].contains(r) ? r : "off")
    }
}
