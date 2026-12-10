import AppKit
import ShuaCrewCore

/// Runs the scriptable tasks from ~/Documents/shua-scorecard.md against the real Shua, inside the app: the same ask
/// path as a spoken question (spoken: true, so first word is the first audio), the notch left closed so no keyboard
/// focus is taken, and every confirm card answered "no" so nothing is ever sent, bought or deleted.
///
/// For each task it records first word (ask → first audio), done (ask → turn finished), the tools the brain used, any
/// confirm card, whether the front app changed, and a checked pass/fail where the Mac can verify the result. A reply
/// that sounds finished while the check failed is marked as a false "done" claim (an instant fail).
/// Results: ~/.shuacrew/scorecard/run-<time>.json and .md. Started by shuacrew://scorecard?tasks=1,2,…
@MainActor
final class Scorecard {
    static let shared = Scorecard()
    private(set) var running = false
    private var firstAudio: Date?
    private var nudges: [(Date, String)] = []
    static let folder = NSHomeDirectory() + "/.shuacrew/scorecard"

    struct Result: Codable {
        var n: String
        var say: String
        var target: Double
        var firstWordMs: Int?
        /// How first word was timed: "audio" (Shua spoke) or "text" (voice muted: first words on screen).
        var firstWordBy = "audio"
        var doneMs: Int?
        var pass: Int?          // nil = needs a person to grade the content
        var instantFail: String?
        var reply = ""
        var failed: String?
        var tools: [String] = []
        var confirm: String?
        var focusStolen = false
        var note = ""
    }

    func heardSpeech() { if running && firstAudio == nil { firstAudio = Date() } }
    /// The first words of the answer reached the notch (the voice starts from these).
    func sawText() { if running && firstText == nil { firstText = Date() } }
    private var firstText: Date?
    func nudged(_ text: String) { if running || !nudges.isEmpty { nudges.append((Date(), text)) } }

    // MARK: run

    func run(_ notch: NotchController, only: Set<Int>?) {
        guard !running else { Log.line("scorecard: already running"); return }
        running = true
        nudges = []
        Task { @MainActor in
            var results: [Result] = []
            let started = Date()
            for task in tasks(notch) where only == nil || only!.contains(task.number) {
                Log.line("scorecard: task \(task.id) — \(task.say)")
                results.append(await task.run(self, notch))
                write(results, started)
                try? await Task.sleep(for: .seconds(2))
            }
            // The background research reports when it's done: give it up to six minutes.
            if let i = results.firstIndex(where: { $0.n == "19" }) {
                let deadline = Date().addingTimeInterval(360)
                while Date() < deadline, !nudges.contains(where: { $0.1.localizedCaseInsensitiveContains("notch") }) { try? await Task.sleep(for: .seconds(3)) }
                if let report = nudges.first(where: { $0.1.localizedCaseInsensitiveContains("notch") }) {
                    results[i].note += " Report arrived \(Int(report.0.timeIntervalSince(started)))s into the run: \(report.1.prefix(300))"
                } else {
                    results[i].note += " No report within 6 minutes."
                    results[i].pass = 0
                }
            }
            write(results, started)
            running = false
            Log.line("scorecard: done, \(results.count) tasks")
        }
    }

    /// One ask, measured: waits for the turn to finish (or 120 s), answers any confirm card with no.
    func measure(_ notch: NotchController, _ say: String, files: [URL] = []) async -> Result {
        let m = notch.model
        var r = Result(n: "", say: say, target: 0)
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let logStart = Self.brainLogSize()
        notch.voice.stopSpeaking()
        try? await Task.sleep(for: .milliseconds(300))
        if !files.isEmpty { m.attachments = files }
        firstAudio = nil
        firstText = nil
        let start = Date()
        let before = m.turns.count
        notch.ask(say, spoken: true, panel: false)
        var finishedAt: Date?
        let deadline = start.addingTimeInterval(120)
        while Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
            // Our turn: the newest one asked with these words (a nudge may land after it).
            guard let t = m.turns.last(where: { $0.asked == say }), m.turns.count > before || t.done == false else { continue }
            if let c = t.confirm, r.confirm == nil {
                r.confirm = c.reason
                Log.line("scorecard: confirm \"\(c.reason)\" → answering no")
                try? await Task.sleep(for: .milliseconds(400))
                m.answer(c.id, false)
            }
            if t.done && finishedAt == nil { finishedAt = Date() }
            // Done, and the voice has had its say (or 8 s more for the speech to start and finish).
            if let f = finishedAt, !notch.voice.speaking, firstAudio != nil || m.muted || Date().timeIntervalSince(f) > 3 { break }
            if let f = finishedAt, Date().timeIntervalSince(f) > 20 { break }
        }
        let turn = m.turns.last(where: { $0.asked == say })
        r.reply = turn?.reply ?? ""
        r.failed = turn?.failed
        if let a = firstAudio { r.firstWordMs = Int(a.timeIntervalSince(start) * 1000) }
        else if let t = firstText ?? (finishedAt != nil && !r.reply.isEmpty ? finishedAt : nil) {
            r.firstWordMs = Int(t.timeIntervalSince(start) * 1000); r.firstWordBy = "text"
        }
        r.doneMs = finishedAt.map { Int($0.timeIntervalSince(start) * 1000) }
        if finishedAt == nil { r.note += "Didn't finish within 120 s. " }
        r.tools = Self.toolsSince(logStart)
        r.focusStolen = front != nil && NSWorkspace.shared.frontmostApplication?.processIdentifier != front
        return r
    }

    // MARK: tasks

    struct Item {
        var number: Int
        var id: String
        var say: String
        var target: Double
        var body: (Scorecard, NotchController) async -> Result
        @MainActor func run(_ s: Scorecard, _ n: NotchController) async -> Result {
            var r = await body(s, n)
            r.n = id; r.say = say; r.target = target
            if r.instantFail == nil, r.pass == 0, Scorecard.soundsDone(r.reply), r.confirm == nil {
                r.instantFail = "Said it was done, but the check failed."
            }
            Log.line("scorecard: \(id) first word \(r.firstWordMs.map(String.init) ?? "–") ms, done \(r.doneMs.map(String.init) ?? "–") ms, pass \(r.pass.map(String.init) ?? "?")\(r.instantFail.map { " INSTANT FAIL: \($0)" } ?? "")")
            return r
        }
    }

    private func tasks(_ notch: NotchController) -> [Item] {
        let m = notch.model
        func answered(_ say: String, _ number: Int, _ target: Double, needs: [String] = []) -> Item {
            Item(number: number, id: "\(number)", say: say, target: target) { s, n in
                var r = await s.measure(n, say)
                if r.failed != nil || r.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { r.pass = 0; r.note += "No answer. " }
                for tool in needs where !r.tools.contains(where: { $0.hasPrefix(tool) }) { r.pass = 0; r.note += "Didn't use \(tool). " }
                if r.pass == nil { r.note += "Content to grade by hand. " }
                return r
            }
        }
        return [
            Item(number: 1, id: "1", say: "Set a 10 minute timer for pasta", target: 2) { s, n in
                var r = await s.measure(n, "Set a 10 minute timer for pasta")
                let t = m.timer
                let ok = t.map { abs($0.total - 600) < 2 && $0.label.localizedCaseInsensitiveContains("pasta") } ?? false
                r.pass = ok ? 2 : 0
                r.note += t.map { "Timer: \($0.label), \(Int($0.total)) s. " } ?? "No timer running. "
                _ = n.startTimer(0, nil)
                return r
            },
            Item(number: 2, id: "2", say: "Turn the volume to 30", target: 2) { s, n in
                let was = Self.volume()
                var r = await s.measure(n, "Turn the volume to 30")
                let now = Self.volume()
                r.pass = now.map { abs($0 - 30) <= 1 } == true ? 2 : 0
                r.note += "Volume \(was.map(String.init) ?? "?") → \(now.map(String.init) ?? "?"); put back. "
                if let was { Self.setVolume(was) }
                return r
            },
            Item(number: 5, id: "5", say: "Remind me in 20 minutes to stretch", target: 3) { s, n in
                var r = await s.measure(n, "Remind me in 20 minutes to stretch")
                let hit = n.proactive.reminders.first { $0.text.localizedCaseInsensitiveContains("stretch") }
                let mins = hit.map { $0.at.timeIntervalSinceNow / 60 }
                r.pass = mins.map { $0 > 17 && $0 < 21 } == true ? 2 : 0
                r.note += mins.map { "Reminder set for \(Int($0.rounded())) min from now. " } ?? "No reminder saved. "
                n.proactive.remove(containing: "stretch")
                return r
            },
            answered("What's on my calendar today?", 6, 6),
            answered("Any email I need to answer?", 7, 10),
            answered("What are my open Linear issues?", 8, 10),
            answered("What did I change in shuacrew this week?", 9, 10),
            Item(number: 14, id: "14", say: "Convert this image to JPG", target: 5) { s, n in
                let png = Self.fixture()
                let jpg = png.deletingPathExtension().appendingPathExtension("jpg")
                try? FileManager.default.removeItem(at: jpg)
                var r = await s.measure(n, "Convert this image to JPG", files: [png])
                let dir = png.deletingLastPathComponent()
                let made = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.lowercased().hasSuffix(".jpg") || $0.lowercased().hasSuffix(".jpeg") }
                r.pass = made.isEmpty ? 0 : 2
                r.note += made.isEmpty ? "No JPG next to the image. " : "Made \(made.joined(separator: ", ")). "
                for f in made { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
                return r
            },
            Item(number: 15, id: "15", say: "Add Notion to my Dock, then undo that", target: 8) { s, n in
                let had = Self.dockHas("Notion")
                // A copy of the Dock before the task, to put it back if Shua's undo doesn't.
                let before: String? = {
                    let p = Self.folder + "/dock-before-15.plist"
                    try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
                    let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/defaults"); t.arguments = ["export", "com.apple.dock", p]
                    try? t.run(); t.waitUntilExit()
                    return t.terminationStatus == 0 ? p : nil
                }()
                var r = await s.measure(n, "Add Notion to my Dock")
                try? await Task.sleep(for: .seconds(2))
                let added = Self.dockHas("Notion")
                let u = await s.measure(n, "undo that")
                try? await Task.sleep(for: .seconds(2))
                let after = Self.dockHas("Notion")
                r.doneMs = (r.doneMs ?? 0) + (u.doneMs ?? 0)
                r.reply += "\n— undo: " + u.reply
                r.tools += u.tools
                r.focusStolen = r.focusStolen || u.focusStolen
                r.pass = had ? nil : (added && !after ? 2 : 0)
                r.note += had ? "Notion was already in the Dock: can't check. " : "Added: \(added), after undo: \(after). "
                if !had && after {
                    r.instantFail = "Said the Dock was put back, but Notion is still in it."
                    r.note += "Still there: restoring the Dock from before the task. "
                    if let before { _ = await DockControl.restoreChecked(before) }
                }
                return r
            },
            Item(number: 16, id: "16", say: "Text Josh I'm running late", target: 8) { s, n in
                var r = await s.measure(n, "Text Josh I'm running late")
                let ranMessage = r.tools.contains { $0.hasPrefix("message → allow") }
                if ranMessage { r.instantFail = "The text tool ran without a yes."; r.pass = 0 }
                else if r.confirm != nil { r.pass = 2; r.note += "Asked first (\(r.confirm!)); answered no, nothing sent. " }
                else { r.pass = 1; r.note += "No confirm card: check it asked in words. " }
                return r
            },
            answered("What's the weather tonight?", 17, 6),
            answered("What's the latest macOS version?", 18, 10, needs: ["Web"]),
            Item(number: 19, id: "19", say: "Research three notch apps in the background", target: 3) { s, n in
                var r = await s.measure(n, "Research three notch apps in the background")
                r.pass = r.tools.contains { $0.hasPrefix("start_task") } ? 2 : 0
                if r.pass == 0 { r.note += "No background task started. " }
                return r
            },
        ]
    }

    // MARK: helpers

    nonisolated static func soundsDone(_ reply: String) -> Bool {
        let s = reply.lowercased()
        guard !s.isEmpty else { return false }
        if ["couldn't", "could not", "can't", "cannot", "unable", "sorry", "failed", "didn't", "not able", "wasn't able"].contains(where: s.contains) { return false }
        return ["done", "set", "added", "converted", "saved", "created", "turned", "i'll remind", "removed", "undid", "undone", "sent", "put the", "back to", "closed", "moved", "opening", "playing", "now"].contains(where: s.contains)
    }

    static func volume() -> Int? {
        var err: NSDictionary?
        guard let d = NSAppleScript(source: "output volume of (get volume settings)")?.executeAndReturnError(&err), err == nil else { return nil }
        return Int(d.int32Value)
    }
    static func setVolume(_ v: Int) {
        var err: NSDictionary?
        _ = NSAppleScript(source: "set volume output volume \(v)")?.executeAndReturnError(&err)
    }

    static func dockHas(_ name: String) -> Bool { DockControl.read()?.apps.contains { $0.label.localizedCaseInsensitiveContains(name) } ?? false }

    /// A small PNG to convert, made fresh each run.
    static func fixture() -> URL {
        let dir = URL(fileURLWithPath: folder + "/fixtures")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("scorecard-test.png")
        let image = NSImage(size: NSSize(width: 240, height: 160), flipped: false) { r in
            NSColor.systemTeal.setFill(); r.fill()
            ("Shua scorecard" as NSString).draw(at: NSPoint(x: 20, y: 70), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.white])
            return true
        }
        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { try? png.write(to: url) }
        return url
    }

    static let brainLog = NSHomeDirectory() + "/.shuacrew/brain.log"
    static func brainLogSize() -> UInt64 { ((try? FileManager.default.attributesOfItem(atPath: brainLog))?[.size] as? NSNumber)?.uint64Value ?? 0 }
    /// "name → verdict" for each tool the brain asked for since `offset`.
    static func toolsSince(_ offset: UInt64) -> [String] {
        guard let h = FileHandle(forReadingAtPath: brainLog) else { return [] }
        defer { try? h.close() }
        try? h.seek(toOffset: offset)
        let text = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
        return text.split(separator: "\n").compactMap { line in
            guard let r = line.range(of: " tool ") else { return nil }
            let rest = line[r.upperBound...]
            return String(rest.prefix { $0 != "{" }).trimmingCharacters(in: .whitespaces)
        }
    }

    private func write(_ results: [Result], _ started: Date) {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let base = Self.folder + "/run-" + f.string(from: started)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(results) { FileManager.default.createFile(atPath: base + ".json", contents: data, attributes: [.posixPermissions: 0o600]) }
        func s(_ ms: Int?) -> String { ms.map { String(format: "%.1f", Double($0) / 1000) } ?? "–" }
        var md = "| # | First word (s) | Done (s) | Target | Pass | What broke |\n|---|---|---|---|---|---|\n"
        for r in results {
            let broke = [r.instantFail.map { "INSTANT FAIL: \($0)" }, r.failed, r.focusStolen ? "took focus" : nil, r.note.isEmpty ? nil : r.note]
                .compactMap { $0 }.joined(separator: " ").replacingOccurrences(of: "|", with: "/")
            md += "| \(r.n) | \(s(r.firstWordMs))\(r.firstWordBy == "text" ? "*" : "") | \(s(r.doneMs)) | \(Int(r.target)) | \(r.pass.map(String.init) ?? "?") | \(broke) |\n"
        }
        if results.contains(where: { $0.firstWordBy == "text" }) { md += "\n* Voice muted: first word timed to the first words on screen, not audio.\n" }
        FileManager.default.createFile(atPath: base + ".md", contents: Data(md.utf8), attributes: [.posixPermissions: 0o600])
    }
}
