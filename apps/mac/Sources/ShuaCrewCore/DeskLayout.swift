import Foundation

/// Tidy my desk: where windows should go. Pure geometry and matching; the app reads and moves the real windows.
/// Rects are in screen points with the origin at the top left (what Accessibility uses).
public enum DeskLayout {
    public struct Rect: Codable, Equatable, Sendable {
        public var x: Double, y: Double, w: Double, h: Double
        public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
        public func near(_ o: Rect, within t: Double = 14) -> Bool { abs(x - o.x) <= t && abs(y - o.y) <= t && abs(w - o.w) <= t && abs(h - o.h) <= t }
    }
    public struct Win: Codable, Equatable, Sendable {
        public var app: String, title: String, frame: Rect
        public init(app: String, title: String, frame: Rect) { self.app = app; self.title = title; self.frame = frame }
    }
    public enum Style: String, Sendable, CaseIterable { case focus, split, grid }

    /// The style that suits how many windows there are: one gets the stage, two share it, more are tiled.
    public static func style(for count: Int) -> Style { count <= 1 ? .focus : count == 2 ? .split : .grid }

    /// Frames for the first `count` windows (front first) inside the usable screen. Never more than six: past that a
    /// grid is confetti, so the rest are left where they are.
    public static func arrange(_ style: Style, count: Int, in s: Rect, gap: Double = 10) -> [Rect] {
        guard count > 0 else { return [] }
        switch style {
        case .focus:
            // One window, centred, wide enough to work in and never wall to wall on a big screen.
            let w = min(max(s.w * 0.68, min(s.w - 2 * gap, 900)), 1680), h = s.h - 2 * gap
            return [Rect(x: (s.x + (s.w - w) / 2).rounded(), y: s.y + gap, w: w.rounded(), h: h.rounded())]
        case .split:
            let w = (s.w - 3 * gap) / 2, h = s.h - 2 * gap
            let both = [Rect(x: s.x + gap, y: s.y + gap, w: w.rounded(), h: h.rounded()), Rect(x: (s.x + 2 * gap + w).rounded(), y: s.y + gap, w: w.rounded(), h: h.rounded())]
            return Array(both.prefix(count))
        case .grid:
            let n = min(count, 6)
            let cols = n <= 2 ? n : n <= 4 ? 2 : 3
            let rows = Int((Double(n) / Double(cols)).rounded(.up))
            let h = (s.h - Double(rows + 1) * gap) / Double(rows)
            var out: [Rect] = []
            for r in 0..<rows {
                // The last row shares the width between whatever is left, so there's never a hole.
                let inRow = r == rows - 1 ? n - cols * (rows - 1) : cols
                let w = (s.w - Double(inRow + 1) * gap) / Double(inRow)
                for c in 0..<inRow {
                    out.append(Rect(x: (s.x + gap + Double(c) * (w + gap)).rounded(), y: (s.y + gap + Double(r) * (h + gap)).rounded(), w: w.rounded(), h: h.rounded()))
                }
            }
            return out
        }
    }

    /// Which open window each saved window is: same app and title first, then same app in order. A saved window whose
    /// app isn't open is skipped; an open window is never used twice. Returns (index into `now`, frame to give it).
    public static func match(saved: [Win], now: [Win]) -> [(index: Int, frame: Rect)] {
        var used = Set<Int>(), out: [(Int, Rect)] = [], later: [Win] = []
        for s in saved {
            if let i = now.indices.first(where: { !used.contains($0) && now[$0].app == s.app && now[$0].title == s.title }) { used.insert(i); out.append((i, s.frame)) }
            else { later.append(s) }
        }
        for s in later {
            if let i = now.indices.first(where: { !used.contains($0) && now[$0].app == s.app }) { used.insert(i); out.append((i, s.frame)) }
        }
        return out.map { (index: $0.0, frame: $0.1) }
    }
}
