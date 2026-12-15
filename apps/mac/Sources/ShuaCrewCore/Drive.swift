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

    /// A signature read from raw BGRA pixels (top row first), the same sampling the live stream uses.
    public static func of(bgra bytes: UnsafePointer<UInt8>, width: Int, height: Int, bytesPerRow stride: Int, columns: Int = 48, rows: Int = 27) -> FrameSignature {
        var cells = [UInt8](repeating: 0, count: columns * rows)
        guard width > 0, height > 0 else { return FrameSignature(columns: columns, rows: rows, cells: cells) }
        for r in 0..<rows {
            let y = min(height - 1, (r * 2 + 1) * height / (rows * 2))
            for c in 0..<columns {
                let x = min(width - 1, (c * 2 + 1) * width / (columns * 2))
                let p = bytes + y * stride + x * 4
                cells[r * columns + c] = UInt8((Int(p[2]) * 77 + Int(p[1]) * 150 + Int(p[0]) * 29) >> 8)
            }
        }
        return FrameSignature(columns: columns, rows: rows, cells: cells)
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
        case .click where args["label"] == nil && args["id"] == nil && (args["x"] == nil || args["y"] == nil): return (nil, "A click step needs id, label, or x and y.")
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

/// Finding words in the text read off the screen (Vision's lines of text, each with its box). Used where an app
/// doesn't name its controls to the Mac (web pages, Electron apps, games): Shua can still wait for, check and click
/// what's written on screen.
public enum TextFind {
    /// Lowercased letters and digits, split into words.
    static func words(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }

    /// Where `want` is written on screen: which line, and the box its words take up. The text reader splits a row
    /// unpredictably ("Sable File Edit" one time, "Sable" + "File Edit" the next), so words are matched along each
    /// row of the screen, across pieces, and each word's box is its share of its piece (a piece can hold several
    /// toolbar items, so a click goes to the words, not the middle of the piece). Best is words that make up whole
    /// pieces exactly; then the fewest other words in the pieces they're in. Nil when it isn't there.
    public static func find(_ want: String, in lines: [(text: String, box: CGRect)]) -> (index: Int, box: CGRect)? {
        let w = words(want)
        guard !w.isEmpty else { return nil }
        // Every word on screen with its piece and its own box.
        struct Word { let text: String; let line: Int; let box: CGRect }
        var all: [Word] = []
        for (i, line) in lines.enumerated() {
            let ws = words(line.text)
            for (k, word) in ws.enumerated() { all.append(Word(text: word, line: i, box: part(of: line.box, text: line.text, words: [word], from: k))) }
        }
        // Rows: pieces whose middles sit at the same height, read left to right.
        var rows: [[Word]] = []
        for word in all.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let r = rows.indices.last, let first = rows[r].first, abs(first.box.midY - word.box.midY) < max(first.box.height, word.box.height) * 0.5 { rows[r].append(word) }
            else { rows.append([word]) }
        }
        var best: (index: Int, extra: Int, box: CGRect)?
        for row in rows {
            let r = row.sorted { $0.box.minX < $1.box.minX }
            guard r.count >= w.count else { continue }
            for at in 0...(r.count - w.count) where (0..<w.count).allSatisfy({ r[at + $0].text == w[$0] }) {
                let hit = r[at..<(at + w.count)]
                // Neighbouring words must be close (same control or label), not across the screen.
                let gaps = zip(hit.dropLast(), hit.dropFirst()).map { $1.box.minX - $0.box.maxX }
                if let widest = gaps.max(), widest > max(hit.map(\.box.height).max() ?? 0, 0.002) * 4 { continue }
                let pieces = Set(hit.map(\.line))
                let extra = pieces.reduce(0) { $0 + words(lines[$1].text).count } - w.count
                if let b = best, b.extra <= extra { continue }
                let box = hit.dropFirst().reduce(hit.first!.box) { $0.union($1.box) }
                best = (hit.first!.line, extra, box)
            }
        }
        return best.map { ($0.index, $0.box) }
    }

    /// Is `want` written anywhere in these lines (whole words, in order)?
    public static func contains(_ want: String, in lines: [String]) -> Bool {
        let w = words(want)
        guard !w.isEmpty else { return false }
        return lines.contains { line in
            let l = words(line)
            return l.count >= w.count && (0...(l.count - w.count)).contains { Array(l[$0..<($0 + w.count)]) == w }
        }
    }

    /// The share of the line's box the matched words cover, by character position (Vision's boxes are per line).
    static func part(of box: CGRect, text: String, words w: [String], from index: Int) -> CGRect {
        let chars = Array(text.lowercased())
        guard !chars.isEmpty else { return box }
        // Character offsets of each word in the line.
        var spans: [(Int, Int)] = []
        var i = 0
        while i < chars.count {
            if chars[i].isLetter || chars[i].isNumber {
                let s = i
                while i < chars.count, chars[i].isLetter || chars[i].isNumber { i += 1 }
                spans.append((s, i))
            } else { i += 1 }
        }
        guard index + w.count - 1 < spans.count else { return box }
        let start = Double(spans[index].0) / Double(chars.count)
        let end = Double(spans[index + w.count - 1].1) / Double(chars.count)
        return CGRect(x: box.minX + box.width * start, y: box.minY, width: max(box.width * (end - start), 1e-4), height: box.height)
    }
}
