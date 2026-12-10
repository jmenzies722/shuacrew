import Foundation

/// How Shua's eyes feel right now. Small, readable at 17 points, and never in the way of what the eyes already say
/// (listening opens them with your voice, speaking pulses them).
public enum Mood: String, Sendable, CaseIterable {
    case calm, sleepy, focused, happy, proud, sorry

    /// One mood from what's going on. A flash (an answer just landed, a task finished, something failed) wins for
    /// its moment; then a long think squints; then the hour: late at night Shua is drowsy too.
    public static func pick(hour: Int, thinkingSeconds: Double?, listening: Bool, flash: Mood?) -> Mood {
        if let flash { return flash }
        if listening { return .calm }
        if let t = thinkingSeconds { return t >= 12 ? .focused : .calm }
        return hour >= 23 || hour < 6 ? .sleepy : .calm
    }

    /// How long a flash stays.
    public var flashSeconds: Double { self == .sorry ? 2.6 : self == .proud ? 2.2 : 1.6 }

    public struct Eyes: Sendable, Equatable {
        /// Eye height against the normal eye (1 = fully open).
        public var open: Double = 1
        /// Degrees each eye leans, inner corners up for positive (worried), down for negative (intent).
        public var tilt: Double = 0
        /// The eye is a little upturned arc (smiling) instead of a pill: left, right.
        public var smile: (left: Bool, right: Bool) = (false, false)
        /// How far the eyes sit below centre, as a share of the face's size.
        public var drop: Double = 0
        /// Seconds between blinks, and how long one lasts.
        public var blinkEvery: ClosedRange<Double> = 2.5...5.5
        public var blinkFor: Double = 0.12
        public static func == (a: Eyes, b: Eyes) -> Bool {
            a.open == b.open && a.tilt == b.tilt && a.smile.left == b.smile.left && a.smile.right == b.smile.right && a.drop == b.drop
                && a.blinkEvery == b.blinkEvery && a.blinkFor == b.blinkFor
        }
    }

    public var eyes: Eyes {
        var e = Eyes()
        switch self {
        case .calm: break
        case .sleepy: e.open = 0.42; e.drop = 0.05; e.blinkEvery = 1.6...3.2; e.blinkFor = 0.42
        case .focused: e.open = 0.58; e.tilt = -16; e.blinkEvery = 4...8
        case .happy: e.smile = (true, true)
        case .proud: e.smile = (false, true) // a wink
        case .sorry: e.open = 0.8; e.tilt = 20; e.drop = 0.04
        }
        return e
    }
}
