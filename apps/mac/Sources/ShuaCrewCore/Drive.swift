import Foundation

/// Controls that reach other people, spend money or remove things. Clicking one always waits for the owner's yes.
/// The brain gates on the label it was given (`policy.ts` riskyControl, same words); the Mac gates on what is really
/// under the pointer, so a click by x/y or by a near-miss label can't slip past.
public enum RiskyControl {
    /// Whole words or phrases, matched case-insensitively on word boundaries.
    static let rules: [(pattern: String, reason: String)] = [
        ("send|send now|send message|send email", "send"),
        ("submit|submit order|submit payment", "submit"),
        ("delete|delete forever|delete permanently|delete account|erase|remove|discard|move to trash|empty trash", "delete"),
        ("purchase|buy|buy now|place order|pay|pay now|checkout|check out|complete order|confirm order|confirm purchase|subscribe|transfer", "pay"),
        ("publish|post|tweet|share now|go live|merge|deploy", "publish"),
    ]

    private static let compiled: [(NSRegularExpression, String)] = rules.compactMap { rule in
        let alternatives = rule.pattern.split(separator: "|").map { NSRegularExpression.escapedPattern(for: String($0)).replacingOccurrences(of: " ", with: "\\s+") }
        guard let re = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])(" + alternatives.joined(separator: "|") + ")(?![\\p{L}\\p{N}])", options: [.caseInsensitive]) else { return nil }
        return (re, rule.reason)
    }

    /// Why pressing a control with this name needs a yes, or nil when it doesn't. Long text (a paragraph, a whole
    /// link sentence) isn't a button label, so it's never judged: only the first 40 characters count.
    public static func reason(for label: String) -> String? {
        let text = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !text.isEmpty else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        for (re, reason) in compiled where re.firstMatch(in: text, range: range) != nil { return reason }
        return nil
    }

    /// The Mac-side backstop: the control really under the pointer is risky, but the label Shua asked for isn't (so
    /// the brain never asked the owner). Returns what the control is, to refuse the click with.
    public static func slipped(asked: String, found: String) -> String? {
        guard reason(for: found) != nil, reason(for: asked) == nil else { return nil }
        return found
    }
}

/// A tiny luminance thumbnail of a screen frame (a grid of cells), cheap enough to take from every frame of a live
/// stream. Two signatures tell whether the screen is still moving.
public struct FrameSignature: Equatable, Sendable {
    public let columns: Int
    public let rows: Int
    public let cells: [UInt8]

    public init(columns: Int, rows: Int, cells: [UInt8]) {
        self.columns = columns; self.rows = rows; self.cells = cells
    }

    /// Fraction of cells (0…1) whose brightness moved by more than `tolerance` (0…255). A caret blinking or a clock
    /// ticking moves one or two cells; a page loading or a sheet sliding in moves many.
    public func change(from other: FrameSignature, tolerance: Int = 10) -> Double {
        guard other.cells.count == cells.count, !cells.isEmpty else { return 1 }
        var moved = 0
        for i in cells.indices where abs(Int(cells[i]) - Int(other.cells[i])) > tolerance { moved += 1 }
        return Double(moved) / Double(cells.count)
    }
}

/// Waits for the screen to settle after an action: done once it has been still for `quiet` seconds, or at `limit`.
/// Fed one signature per frame; replaces the fixed sleeps a screenshot loop needs.
public struct Settle: Sendable {
    public let quiet: TimeInterval
    public let limit: TimeInterval
    /// Below this fraction of changed cells the screen counts as still (cursor blink, spinner in a corner).
    public let threshold: Double
    private let start: TimeInterval
    private var last: FrameSignature?
    private var stillSince: TimeInterval
    public private(set) var moved = false

    public init(at start: TimeInterval, quiet: TimeInterval = 0.25, limit: TimeInterval = 1.6, threshold: Double = 0.004) {
        self.start = start; self.quiet = quiet; self.limit = limit; self.threshold = threshold
        stillSince = start
    }

    public enum State: Equatable { case waiting, settled, timedOut }

    /// Feed the newest frame's signature taken at `time`.
    public mutating func feed(_ sig: FrameSignature, at time: TimeInterval) -> State {
        if let last, sig.change(from: last) > threshold {
            moved = true
            stillSince = time
        }
        last = sig
        return state(at: time)
    }

    /// Where things stand at `time` with no new frame (a still screen sends no frames at all).
    public func state(at time: TimeInterval) -> State {
        if time - start >= limit { return .timedOut }
        // Don't call it settled before the app has had a moment to react at all.
        if time - stillSince >= quiet, time - start >= quiet { return .settled }
        return .waiting
    }
}

/// One step of a `do` batch: what the brain asked for, in the Mac's terms.
public struct DriveStep: Equatable, Sendable {
    public enum Kind: String, Sendable { case click, type, key, scroll, wait, open }
    public var kind: Kind
    public var args: [String: String]

    public init(kind: Kind, args: [String: String]) { self.kind = kind; self.args = args }

    /// Parse one step; nil with a reason when it can't run.
    public static func parse(_ raw: [String: Any]) -> (step: DriveStep?, error: String?) {
        guard let what = (raw["do"] as? String)?.lowercased(), let kind = Kind(rawValue: what) else {
            return (nil, "Each step needs do: click, type, key, scroll, wait or open.")
        }
        var args: [String: String] = [:]
        for (k, v) in raw where k != "do" {
            if let s = v as? String { args[k] = s } else if let n = v as? NSNumber { args[k] = n.stringValue }
        }
        switch kind {
        case .click where args["label"] == nil && (args["x"] == nil || args["y"] == nil): return (nil, "A click step needs label, or x and y.")
        case .type where args["text"] == nil: return (nil, "A type step needs text.")
        case .key where args["keys"] == nil: return (nil, "A key step needs keys.")
        case .open where args["target"] == nil: return (nil, "An open step needs target.")
        default: return (DriveStep(kind: kind, args: args), nil)
        }
    }

    /// Keys that commonly send or submit (⌘Return in Mail, Messages, Slack, most composers).
    public var sendsByKey: Bool {
        guard kind == .key, let keys = args["keys"]?.lowercased().replacingOccurrences(of: " ", with: "") else { return false }
        return ["cmd+return", "cmd+enter", "command+return", "command+enter", "cmd+shift+d"].contains(keys)
    }
}
