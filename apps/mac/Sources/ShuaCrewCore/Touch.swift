import Foundation

/// What something said or typed while Shua is still working should do.
public enum Steer: Equatable, Sendable {
    case stop, steer, ask

    static let stops: Set<String> = ["stop", "cancel", "never mind", "nevermind", "forget it", "stop that", "cancel that", "that's enough", "thats enough", "abort"]

    /// A plain "stop" ends the work. Anything else said while a turn is running adjusts that turn. With nothing
    /// running, it is a new ask.
    public static func kind(_ text: String, running: Bool) -> Steer {
        guard running else { return .ask }
        let plain = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
        return stops.contains(plain) ? .stop : .steer
    }
}

/// Scrubbing a timer by dragging across it.
public enum TimerScrub {
    /// The size of one step for a timer with this much left: fine when short, coarse when long.
    public static func step(left: TimeInterval) -> TimeInterval { left < 120 ? 10 : left < 900 ? 30 : left < 3600 ? 60 : 300 }

    /// Seconds left after dragging `points` sideways from `start` (right adds time). Snapped to the step, at least
    /// one step, at most 12 hours.
    public static func left(start: TimeInterval, points: Double, perStep: Double = 14) -> TimeInterval {
        let s = step(left: start)
        let snapped = (start / s).rounded() * s + (points / perStep).rounded() * s
        return min(max(snapped, s), 12 * 3600)
    }
}

/// The tiles you can pin under the peek.
public enum ShelfTile: String, CaseIterable, Sendable, Identifiable {
    case next, weather, focus, today, streak, timer
    public var id: String { rawValue }
    public static let most = 4
    public static let standard: [ShelfTile] = [.next, .weather, .focus, .today]

    public var name: String {
        switch self {
        case .next: "Up next"
        case .weather: "Weather"
        case .focus: "Focus"
        case .today: "Today"
        case .streak: "Streak"
        case .timer: "Timer"
        }
    }

    /// The saved choice ("next,focus"): unknown names dropped, no repeats, four at most. Nil or unreadable is the standard set; "" is none.
    public static func parse(_ saved: String?) -> [ShelfTile] {
        guard let saved else { return standard }
        var out: [ShelfTile] = []
        for part in saved.split(separator: ",") { if let t = ShelfTile(rawValue: String(part)), !out.contains(t) { out.append(t) } }
        return Array(out.prefix(most))
    }
    public static func save(_ tiles: [ShelfTile]) -> String { tiles.prefix(most).map(\.rawValue).joined(separator: ",") }

    /// Tapping a tile: on if there's room, off if it was on.
    public static func toggled(_ tile: ShelfTile, in tiles: [ShelfTile]) -> [ShelfTile] {
        if tiles.contains(tile) { return tiles.filter { $0 != tile } }
        return tiles.count < most ? tiles + [tile] : tiles
    }

    public static func clock(seconds: Double) -> String {
        let m = Int(seconds / 60)
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
    }
}
