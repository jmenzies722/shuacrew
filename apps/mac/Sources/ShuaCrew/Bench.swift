import AppKit
import Foundation
import SwiftUI

/// A fixed set of real questions, asked one after another through the real notch and brain, timed stage by stage.
/// `SHUACREW_BENCH=<file.md>` (with SHUACREW_NOTCH_SNAPSHOT set, so hotkeys and nudges stay off): writes a table and
/// the raw traces next to it. Every question is harmless: nothing is clicked, typed, sent or changed.
@MainActor
enum Bench {
    static let asks: [(label: String, text: String)] = [
        ("math", "What's 17 times 23?"),
        ("define", "Explain what a mutex is in one sentence."),
        ("front app", "Which app am I using right now? One short sentence."),
        ("screen", "Describe what's on my screen in one sentence."),
        ("weather", "What's the weather in New York today?"),
        ("news fact", "Who won the most recent Formula 1 race?"),
        ("card, no web", "Give me three tips for better sleep as a card."),
        ("local file", "How many items are in my Downloads folder? Just the number."),
        ("research + card", "Compare the two newest MacBook Air and MacBook Pro models in a card, with sources."),
        ("pictures", "Search the web for three famous lighthouses and show me pictures of them."),
    ]

    static func run(_ notch: NotchController, to path: String) async {
        let m = notch.model
        func ask(_ text: String) async -> SpeedLog.Trace? {
            let before = SpeedLog.shared.traces.count
            notch.ask(text, spoken: false)
            let started = Date()
            while SpeedLog.shared.traces.count == before, Date().timeIntervalSince(started) < 180 { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(1200))
            return SpeedLog.shared.traces.count > before ? SpeedLog.shared.traces.last : nil
        }
        // One unmeasured question first, so the table shows a warm conversation, not the launch.
        _ = await ask("Say hi in three words.")
        var rows: [String] = []
        var traces: [SpeedLog.Trace] = []
        func s(_ ms: Int?) -> String { ms.map { String(format: "%.1f", Double($0) / 1000) } ?? "–" }
        // SHUACREW_BENCH_ASKS=<file>: your own asks, one "label|question" a line; "!guest on" / "!guest off" switch guest mode.
        var list = asks
        if let file = ProcessInfo.processInfo.environment["SHUACREW_BENCH_ASKS"], let raw = try? String(contentsOfFile: file, encoding: .utf8) {
            list = raw.split(separator: "\n").map { line in
                let p = line.split(separator: "|", maxSplits: 1).map(String.init)
                return p.count == 2 ? (p[0], p[1]) : (String(line), String(line))
            }
        }
        var answers = ""
        for (label, text) in list {
            // "!no": says no to the next confirm card (and notes whether a second opinion reached it first).
            if text == "!no" {
                Task { @MainActor in
                    for _ in 0..<600 { if m.turns.last?.confirm != nil { break }; try? await Task.sleep(for: .milliseconds(100)) }
                    guard let c = m.turns.last?.confirm else { Log.line("bench: no confirm card came"); return }
                    try? await Task.sleep(for: .seconds(6))
                    let now = m.turns.last?.confirm
                    Log.line("bench: confirm card \"\(c.reason)\", second opinion \(now?.opinion.map { "\($0.risk): \($0.note)" } ?? "none yet"); answering no")
                    m.answer(c.id, false)
                }
                continue
            }
            if text.hasPrefix("!guest") { notch.setGuest(text.hasSuffix("on")); try? await Task.sleep(for: .seconds(4)); continue }
            guard let t = await ask(text) else { rows.append("| \(label) | timed out |||||||"); continue }
            traces.append(t)
            let tools = t.tools.isEmpty ? "–" : t.tools.map { "\($0.name) \(s($0.ms))" }.joined(separator: ", ")
            let cards = m.turns.last?.cards.count ?? 0
            rows.append("| \(label) | \(s(t.sentMs)) | \(s(t.firstEventMs)) | \(s(t.firstWordMs)) | \(tools) | \(s(t.cardMs)) | \(s(t.totalMs)) | \(t.failed ? "FAILED" : cards > 0 ? "card" : "ok") |")
            answers += "## \(label)\nQ: \(text)\nA: \(m.turns.last?.reply ?? "")\nCards: \((m.turns.last?.cards ?? []).map { "\($0.kind) \($0.title ?? "")" }.joined(separator: ", "))\nSteps: \((m.turns.last?.steps ?? []).joined(separator: " → "))\nPlan: \(m.turns.last?.plan.map { "\($0)" } ?? "none")\nCheck: \(m.turns.last?.check.map { "\($0)" } ?? "none")\nLesson: \(m.turns.last?.lesson ?? "none")\n\n"
            Log.line("bench: \(label) done in \(t.totalMs ?? -1) ms")
        }
        let totals = traces.compactMap(\.totalMs).sorted(), words = traces.compactMap(\.firstWordMs).sorted()
        var out = "| ask | sent | first event | first word | tools (s) | card | total | result |\n|---|---|---|---|---|---|---|---|\n" + rows.joined(separator: "\n") + "\n\n"
        out += "median first word \(s(words.isEmpty ? nil : words[words.count / 2])) s · median total \(s(totals.isEmpty ? nil : totals[totals.count / 2])) s · sum \(s(totals.reduce(0, +))) s · \(traces.count)/\(asks.count) answered\n"
        try? out.write(toFile: path, atomically: true, encoding: .utf8)
        try? answers.write(toFile: path + ".answers.md", atomically: true, encoding: .utf8)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = .prettyPrinted
        try? enc.encode(traces).write(to: URL(fileURLWithPath: path + ".json"))
        Log.line("bench written to \(path)")
        withAnimation(Theme.spring) { m.turns = []; m.mode = .rest }
    }
}
