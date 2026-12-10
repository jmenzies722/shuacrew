import Foundation

/// Staying out of the way: the notch sits over the top of whatever you're working in, so it must never take the
/// keyboard you're typing with, open because the pointer passed by, or stay over your work once you carry on.
public enum WorkAware {
    /// Why the panel is opening. Only something you did to the notch itself may take the keyboard.
    public enum Opening: Sendable { case youOpenedIt, spokenAsk, nudge, confirm, card }

    /// Whether asking opens the chat. Typed asks always do (you opened it). A spoken ask stays in the notch (just the
    /// wave) when "keep it minimal" is on, unless Shua's voice is muted: then the chat is the only way to get the answer.
    public static func opensChat(spoken: Bool, minimal: Bool, muted: Bool) -> Bool { !(spoken && minimal && !muted) }

    public static func takesKeyboard(_ why: Opening, enabled: Bool) -> Bool { !enabled || why == .youOpenedIt }

    /// The pointer has rested on the notch: is that a wish to peek? Not while a button is down (you're dragging a
    /// window or a selection past it), and not right after a keystroke (you're typing; the pointer just lives there).
    public static func mayPeek(buttonDown: Bool, sinceKey: Double, enabled: Bool) -> Bool {
        !enabled || (!buttonDown && sinceKey >= 1.0)
    }

    /// How long the pointer must rest on the notch before it peeks: your setting, but never a mere brush past.
    public static func peekDelay(_ chosen: Double, enabled: Bool) -> Double { enabled ? max(chosen, 0.28) : chosen }

    /// Keystrokes in another app while the panel is showing. A few in a row means you've gone back to work.
    public struct Typing: Sendable {
        public private(set) var keys: [Double] = []
        public init() {}
        /// True once three keys landed within two seconds.
        public mutating func key(at t: Double) -> Bool {
            keys.append(t)
            keys.removeAll { t - $0 > 2 }
            return keys.count >= 3
        }
        public mutating func reset() { keys = [] }
    }

    public struct Showing: Sendable {
        public var open = false, glance = false
        public var hasKeyboard = false, pointerInside = false
        public var confirmWaiting = false, clips = false, files = false
        public init() {}
    }

    /// You went back to work with the panel up: should it tuck into the notch? Never while it holds something you
    /// were in the middle of (a yes/no, the clipboard list, dropped files) or while you're using it.
    public static func shouldTuck(_ s: Showing, enabled: Bool) -> Bool {
        guard enabled, s.open || s.glance, !s.hasKeyboard, !s.pointerInside else { return false }
        if s.open && (s.confirmWaiting || s.clips || s.files) { return false }
        return true
    }
}
