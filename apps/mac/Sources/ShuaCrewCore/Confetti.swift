import Foundation

/// A burst of confetti out of the notch: where each piece is at a moment. No state and no randomness at draw time
/// (every piece's path comes from its number and the burst's seed), so the view just asks "where are you at t?".
public enum Confetti {
    public struct Piece: Sendable, Equatable {
        public var x: Double, y: Double       // points from the notch's bottom centre (y grows downward)
        public var spin: Double               // radians
        public var alpha: Double
        public var color: Int                 // index into the palette
        public var wide: Double, tall: Double
    }
    public static let seconds = 1.9
    public static let count = 46

    private static func noise(_ n: Int, _ salt: Int, _ seed: Int) -> Double {
        var v = UInt64(truncatingIfNeeded: n &* 374_761_393 &+ salt &* 668_265_263 &+ seed &* 2_147_483_647)
        v = (v ^ (v >> 13)) &* 1_274_126_177
        v ^= v >> 16
        return Double(v % 10_000) / 10_000
    }

    /// The pieces at `t` seconds after the burst (empty once it's over). `width`: the notch's width, where they start.
    public static func pieces(at t: Double, seed: Int, width: Double) -> [Piece] {
        guard t >= 0, t < seconds else { return [] }
        return (0..<count).map { n in
            let start = (noise(n, 1, seed) - 0.5) * width * 0.9
            let vx = (noise(n, 2, seed) - 0.5) * 300          // sideways throw
            let vy = 40 + noise(n, 3, seed) * 150             // downward push
            let delay = noise(n, 4, seed) * 0.18
            let life = max(0, t - delay)
            let drag = 1 - exp(-life * 2.2)                   // the throw fades, gravity takes over
            let sway = sin(life * (5 + noise(n, 5, seed) * 4) + Double(n)) * 9
            let fade = min(1, max(0, (seconds - t) / 0.5)) * min(1, life / 0.06)
            return Piece(x: start + vx * drag / 2.2 + sway * min(1, life), y: vy * drag / 2.2 + 210 * life * life,
                         spin: life * (4 + noise(n, 6, seed) * 9) * (n % 2 == 0 ? 1 : -1), alpha: fade,
                         color: n % 6, wide: 4 + noise(n, 7, seed) * 4, tall: 6 + noise(n, 8, seed) * 5)
        }
    }
}
