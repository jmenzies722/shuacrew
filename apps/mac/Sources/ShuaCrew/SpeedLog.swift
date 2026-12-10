import Foundation

/// How fast Shua is, kept for the last 40 questions (memory only): instant commands, time to Shua's first word, and
/// time to a finished answer. Settings shows the medians so a slowdown is spotted early.
@MainActor
final class SpeedLog: ObservableObject {
    static let shared = SpeedLog()
    @Published private(set) var quick: [Int] = []
    @Published private(set) var firstWord: [Int] = []
    @Published private(set) var answer: [Int] = []

    func add(quick ms: Int) { push(&quick, ms) }
    func add(firstWord ms: Int) { push(&firstWord, ms) }
    func add(answer ms: Int) { push(&answer, ms) }

    // MARK: Where the time went

    /// One question, stage by stage. Every time is milliseconds since you asked.
    struct Trace: Codable, Identifiable {
        struct Tool: Codable { var name: String; var at: Int; var ms: Int?; var ok: Bool? }
        var id = UUID()
        var when = Date()
        var ask: String
        /// The question left for the brain (the screen was captured by then).
        var sentMs: Int?
        /// The model started answering (its first event of any kind).
        var firstEventMs: Int?
        var firstWordMs: Int?
        var tools: [Tool] = []
        var cardMs: Int?
        var totalMs: Int?
        /// What the brain itself reported for the turn.
        var brainMs: Int?
        var failed = false
        var toolMs: Int { tools.compactMap(\.ms).reduce(0, +) }
    }

    @Published private(set) var traces: [Trace] = []
    private var open: Trace?
    private var started = Date()
    private var now: Int { Int(Date().timeIntervalSince(started) * 1000) }
    static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".shuacrew/speed.jsonl")

    func begin(ask: String) { started = Date(); open = Trace(ask: String(ask.prefix(60))) }
    func sent() { open?.sentMs = now }
    func firstEvent() { if open?.firstEventMs == nil { open?.firstEventMs = now } }
    func word() { if open?.firstWordMs == nil { open?.firstWordMs = now } }
    func toolStart(_ name: String) { open?.tools.append(.init(name: name, at: now)) }
    func toolEnd(_ name: String, ms: Int, ok: Bool) {
        guard var t = open else { return }
        // The brain names connector tools "app:tool"; the start event carries the bare tool name.
        let bare = name.split(separator: ":").last.map(String.init) ?? name
        if let i = t.tools.firstIndex(where: { $0.ms == nil && ($0.name == name || $0.name == bare || $0.name.hasSuffix(bare)) }) { t.tools[i].ms = ms; t.tools[i].ok = ok }
        else { t.tools.append(.init(name: name, at: max(0, now - ms), ms: ms, ok: ok)) }
        open = t
    }
    func card() { if open?.cardMs == nil { open?.cardMs = now } }
    func finish(brainMs: Int?, failed: Bool) {
        guard var t = open else { return }
        open = nil
        t.totalMs = now; t.brainMs = brainMs; t.failed = failed
        traces.append(t)
        if traces.count > 40 { traces.removeFirst(traces.count - 40) }
        Log.line("speed: sent \(t.sentMs ?? -1) · first event \(t.firstEventMs ?? -1) · first word \(t.firstWordMs ?? -1) · tools \(t.tools.map { "\($0.name) \($0.ms ?? -1)" }.joined(separator: ", ")) · card \(t.cardMs ?? -1) · total \(t.totalMs ?? -1) ms")
        // Kept on this Mac only (0600), a line per question, trimmed to the last 500.
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let line = try? enc.encode(t), let text = String(data: line, encoding: .utf8) else { return }
        let url = Self.file
        DispatchQueue.global(qos: .utility).async {
            var lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            lines.append(text)
            if lines.count > 500 { lines.removeFirst(lines.count - 500) }
            try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }

    private func push(_ list: inout [Int], _ ms: Int) {
        list.append(ms)
        if list.count > 40 { list.removeFirst(list.count - 40) }
    }

    static func median(_ list: [Int]) -> Int? {
        guard !list.isEmpty else { return nil }
        return list.sorted()[list.count / 2]
    }

    static func show(_ ms: Int?) -> String {
        guard let ms else { return "–" }
        return ms < 1000 ? "\(ms) ms" : String(format: "%.1f s", Double(ms) / 1000)
    }
}
