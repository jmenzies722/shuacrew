import AppKit
import ShuaCrewCore
import ScreenCaptureKit
import SwiftUI

/// Proof without touching the keyboard or mouse: put the notch in each state, capture only the notch's own window
/// with ScreenCaptureKit, and write PNGs next to `path` (…-rest.png, …-live.png, …-peek.png, …-open.png, …-chat.png),
/// plus the lock-screen card rendered off-screen (…-lock.png). The chat shot is a real question to the real brain.
@MainActor
enum Snapshots {
    static func run(_ notch: NotchController, to path: String) async {
        let base = path.replacingOccurrences(of: ".png", with: "")
        let m = notch.model
        notch.frozen = true
        defer { notch.frozen = false }
        try? await Task.sleep(for: .seconds(2))
        await shot(notch, "\(base)-rest.png")
        // SHUACREW_SNAPSHOT_FEATURES=1: only the newer notch states (no brain, nothing changed on the Mac).
        if ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_FEATURES"] != nil { await features(notch, base); return }
        // SHUACREW_SNAPSHOT_DESIGN=1: the look of everything (notch states, a mock streamed answer with cards, every
        // Settings page) without asking the brain or changing anything on the Mac.
        if ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_DESIGN"] != nil { await design(notch, base); return }
        // SHUACREW_SNAPSHOT_SETTINGS=1: only the app window's pages (a minute instead of seven).
        if ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_SETTINGS"] != nil { await settingsPages(base); return }
        // Look to talk: the glow as a glance charges, and teaching Shua your look.
        for g in [0.45, 0.95] {
            m.gaze = g; try? await Task.sleep(for: .milliseconds(500))
            await shot(notch, "\(base)-look-\(Int(g * 100)).png")
        }
        m.gaze = 0
        m.lookLesson = .init(title: "Look at the notch", detail: "Eyes right here, like you're about to talk to Shua.", symbol: "eye", progress: 0.6)
        withAnimation(Theme.spring) { m.mode = .peek }; try? await Task.sleep(for: .milliseconds(800))
        await shot(notch, "\(base)-look-lesson.png")
        m.lookLesson = .init(title: "Got it", detail: "Glance at the notch, then just talk.", symbol: "checkmark", progress: 1, done: true)
        try? await Task.sleep(for: .milliseconds(700))
        await shot(notch, "\(base)-look-done.png")
        m.lookLesson = nil
        withAnimation(Theme.spring) { m.mode = .rest }; try? await Task.sleep(for: .milliseconds(600))
        if ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_LOOK_ONLY"] != nil { return }
        m.activity = .thinking("Thinking"); try? await Task.sleep(for: .milliseconds(700))
        await shot(notch, "\(base)-live.png")
        m.activity = .idle
        // Music states are shown in the model only: nothing is played or paused for real.
        let real = m.playing
        if var p = m.playing { p.playing = true; p.position = max(p.position, 42); p.stamp = Date(); m.playing = p }
        try? await Task.sleep(for: .milliseconds(700))
        await shot(notch, "\(base)-music.png")
        withAnimation(Theme.spring) { m.mode = .peek }; try? await Task.sleep(for: .milliseconds(800))
        await shot(notch, "\(base)-peek.png")
        m.playing = nil; try? await Task.sleep(for: .milliseconds(700))
        await shot(notch, "\(base)-peek-idle.png")
        m.playing = real
        withAnimation(Theme.spring) { m.mode = .open }; try? await Task.sleep(for: .milliseconds(800))
        await shot(notch, "\(base)-open.png")
        let question = ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_ASK"] ?? "Which app am I using right now, and what's playing in Music, if anything?"
        let started = Date()
        // SHUACREW_SNAPSHOT_SPOKEN=1 asks as if spoken, so the reply is read aloud (checks the voice end to end).
        notch.ask(question, spoken: ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_SPOKEN"] != nil)
        while m.turns.last?.done != true, Date().timeIntervalSince(started) < 120 { try? await Task.sleep(for: .milliseconds(200)) }
        // Cards with pictures get a moment for the pictures to arrive.
        try? await Task.sleep(for: .milliseconds(m.turns.last?.cards.isEmpty == false ? 6000 : 600))
        await shot(notch, "\(base)-chat.png")
        if let cards = m.turns.last?.cards, !cards.isEmpty {
            let lines = cards.map { c in "card \(c.kind): " + c.items.map { "\($0.title) <\($0.url ?? "-")>" }.joined(separator: " | ") }
            try? lines.joined(separator: "\n").write(toFile: "\(base)-cards.txt", atomically: true, encoding: .utf8)
        }
        let turn = m.turns.last
        let report = "asked: \(question)\nreply: \(turn?.reply ?? "")\nsteps: \(turn?.steps ?? [])\nfailed: \(turn?.failed ?? "-")\nms: \(turn?.ms ?? -1)\nwall: \(Int(Date().timeIntervalSince(started) * 1000))\n"
        try? report.write(toFile: "\(base)-chat.txt", atomically: true, encoding: .utf8)
        // The lock card, live: a real question in locked mode, then the card captured in a normal window.
        m.locked = true
        let lockQuestion = ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_LOCK_ASK"] ?? "Read my Downloads folder and tell me the newest file."
        let lockStarted = Date()
        notch.ask(lockQuestion, spoken: false)
        while m.turns.last?.done != true, Date().timeIntervalSince(lockStarted) < 60 { try? await Task.sleep(for: .milliseconds(200)) }
        try? "locked asked: \(lockQuestion)\nlocked reply: \(m.turns.last?.reply ?? "")\n".write(toFile: "\(base)-lock.txt", atomically: true, encoding: .utf8)
        await lockShot(m, to: "\(base)-lock.png")
        // The other looks too (and put the owner's choice back).
        let chosen = Prefs.shared.lockStyle
        for style in [Prefs.CardStyle.midnight, .frosted] {
            Prefs.shared.lockStyle = style
            try? await Task.sleep(for: .milliseconds(1200))
            await lockShot(m, to: "\(base)-lock-\(style.rawValue).png")
        }
        Prefs.shared.lockStyle = chosen
        // Listening on the lock screen (the edge glow), then lyrics under the player (the owner's choice put back after).
        m.activity = .listening
        await lockShot(m, to: "\(base)-lock-listening.png")
        m.activity = .idle
        if m.playing != nil {
            let lyricsWere = m.showLyrics
            m.showLyrics = true
            try? await Task.sleep(for: .seconds(4))
            await lockShot(m, to: "\(base)-lock-lyrics.png")
            m.showLyrics = lyricsWere
        }
        m.locked = false
        withAnimation(Theme.spring) { m.mode = .rest }
        if ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_LEARN"] != nil {
            MacProfile.shared.learn()
            let n = SettingsWindow.shared.snapshotWindow(.knowledge)
            try? await Task.sleep(for: .milliseconds(1400))
            _ = await capture(n, "\(base)-learning.png")
            let t0 = Date()
            while MacProfile.shared.running, Date().timeIntervalSince(t0) < 90 { try? await Task.sleep(for: .milliseconds(200)) }
            Log.line("learn took \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
            // A fresh conversation now knows the Mac: ask it something only the profile answers.
            try? await Task.sleep(for: .seconds(2))
            let q = "Without using any tools, name three of my code projects I touched most recently, and how many apps I have."
            let started = Date()
            notch.ask(q, spoken: false)
            while m.turns.last?.done != true, Date().timeIntervalSince(started) < 60 { try? await Task.sleep(for: .milliseconds(200)) }
            try? "asked: \(q)\nreply: \(m.turns.last?.reply ?? "")\nsteps: \(m.turns.last?.steps ?? [])\n".write(toFile: "\(base)-learned.txt", atomically: true, encoding: .utf8)
        }
        // Settings, page by page, in a window that never takes focus.
        // The drop shelf: every file action on sample files (SHUACREW_SNAPSHOT_FILES, a folder), then the shelf itself.
        if let dir = ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_FILES"] {
            let f = { (name: String) in (dir as NSString).appendingPathComponent(name) }
            let plan: [(String, [String])] = [
                ("to_jpg", [f("icon.png")]), ("to_heic", [f("icon.png")]), ("compress_image", [f("icon.png")]), ("resize_half", [f("icon.png")]),
                ("cutout", [f("icon.png")]), ("ocr", [f("scan.png")]), ("images_to_pdf", [f("icon.png"), f("scan.png")]),
                ("compress_pdf", [f("note.pdf")]), ("pdf_text", [f("note.pdf")]), ("pdf_to_images", [f("note.pdf")]), ("merge_pdf", [f("note.pdf"), f("note.pdf")]),
                ("to_mp4", [f("clip.mov")]), ("compress_video", [f("clip.mov")]), ("to_gif", [f("clip.mov")]), ("extract_audio", [f("clip.mov")]),
                ("to_m4a", [f("voice.aiff")]), ("to_wav", [f("voice.aiff")]),
                ("doc_to_pdf", [f("plan.md")]), ("to_docx", [f("note.txt")]), ("to_txt", [f("plan.md")]),
                ("zip", [f("note.txt"), f("plan.md")]), ("unzip", [f("Archive.zip")]), ("copy_path", [f("note.txt")]),
            ]
            var report = ""
            let clip = NSPasteboard.general.string(forType: .string) // some actions copy text: put the owner's clipboard back after
            for (op, files) in plan {
                let t = Date()
                let r = await FileWorks.run(op, files)
                report += "\(r.ok ? "ok  " : "FAIL") \(op) \(Int(Date().timeIntervalSince(t) * 1000)) ms: \(r.message.replacingOccurrences(of: "\n", with: " ").prefix(150))\n"
            }
            if let clip { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(clip, forType: .string) }
            try? report.write(toFile: "\(base)-files.txt", atomically: true, encoding: .utf8)
            // Dragging three files over the resting notch, then the swallow.
            withAnimation(Theme.spring) { m.mode = .rest }
            try? await Task.sleep(for: .milliseconds(500))
            m.dropPreview = [f("icon.png"), f("scan.png"), f("note.pdf")].map { URL(fileURLWithPath: $0) }
            m.dropHover = true
            try? await Task.sleep(for: .milliseconds(900))
            await shot(notch, "\(base)-drop-hover.png")
            m.swallowing = true
            try? await Task.sleep(for: .milliseconds(140))
            await shot(notch, "\(base)-drop-swallow.png")
            m.swallowing = false; m.dropHover = false; m.dropPreview = []
            withAnimation(Theme.spring) { m.attachments = [URL(fileURLWithPath: f("clip.mov"))]; m.mode = .open }
            notch.runFileAction(FileActions.named("to_gif")!)
            try? await Task.sleep(for: .milliseconds(250))
            await shot(notch, "\(base)-shelf-running.png")
            while m.shelfJobs.last?.running == true { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(600))
            await shot(notch, "\(base)-shelf.png")
            withAnimation(Theme.spring) { m.attachments = [] }
        }
        // A timer in the resting notch.
        _ = notch.startTimer(90, "Pasta")
        withAnimation(Theme.spring) { m.mode = .rest }
        let savedPlaying = m.playing
        m.playing = nil
        try? await Task.sleep(for: .milliseconds(700))
        await shot(notch, "\(base)-timer.png")
        m.playing = savedPlaying
        _ = notch.startTimer(0, nil)
        // Music fading while Shua talks: read the player's volume before, during and after.
        if let p = m.playing, p.playing, ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_DUCK"] != nil {
            let read = { () -> String in
                var e: NSDictionary?
                return NSAppleScript(source: "tell application \"\(p.app)\" to get sound volume")?.executeAndReturnError(&e).stringValue ?? "?"
            }
            let before = read()
            m.activity = .speaking
            try? await Task.sleep(for: .milliseconds(1200))
            let during = read()
            m.activity = .idle
            try? await Task.sleep(for: .milliseconds(2200))
            Log.line("duck test \(p.app): before \(before), during \(during), after \(read())")
        }
        await settingsPages(base)
    }

    private static func settingsPages(_ base: String) async {
        for page in [SettingsPage.home, .chats, .brain, .general, .shua, .senses, .knowledge, .notch, .playing, .lock, .dock, .power, .permissions] {
            let n = SettingsWindow.shared.snapshotWindow(page)
            // The brain map grows in over about 1.4 s: catch it grown, not mid-ripple.
            try? await Task.sleep(for: .milliseconds(page == .brain ? 2000 : 700))
            for _ in 1...3 { if await capture(n, "\(base)-settings-\(page.rawValue).png") { break }; try? await Task.sleep(for: .milliseconds(400)) }
        }
        // The end of the Shua page: memory, connections and safety sit below the fold.
        SettingsWindow.shared.snapshotBottom = true
        let full = SettingsWindow.shared.snapshotWindow(.shua)
        try? await Task.sleep(for: .milliseconds(700))
        for _ in 1...3 { if await capture(full, "\(base)-settings-shua-full.png") { break }; try? await Task.sleep(for: .milliseconds(400)) }
        SettingsWindow.shared.snapshotBottom = false
        SettingsWindow.shared.hide()
        Log.line("snapshots written to \(base)-*.png")
    }

    /// Driving: the HUD, the glowing edge and marks as they look mid-task, plus live eyes measured (start time, frame
    /// size, how long a still screen takes to count as settled, a look straight from the stream). Nothing is clicked.
    private static func driveRehearsal(_ notch: NotchController, _ base: String) async {
        let pause = { (ms: Int) async in try? await Task.sleep(for: .milliseconds(ms)) }
        let windows = await Driving.shared.demo()
        await pause(500)
        if let hud = windows.first { _ = await capture(hud, "\(base)-drive-hud.png") }
        if ShuaOrb.enabled, let orb = Driving.shared.orb.windowNumber {
            // The orb in each state, beside a spot on the left and then near the right edge (the pill flips).
            let o = Driving.shared.orb
            o.update("Clicking Compose", step: 2, total: 5); await pause(400)
            _ = await capture(orb, "\(base)-orb-acting.png")
            o.thinking(); await pause(500)
            _ = await capture(orb, "\(base)-orb-thinking.png")
            o.listening(true); await pause(500)
            _ = await capture(orb, "\(base)-orb-listening.png")
            o.listening(false)
            o.failed("Couldn't click “Search”"); await pause(700)
            _ = await capture(orb, "\(base)-orb-failed.png")
            if let screen = NSScreen.main { o.follow(CGPoint(x: screen.frame.maxX - 90, y: screen.frame.height * 0.3)) }
            o.waiting("press “Send”"); await pause(600)
            _ = await capture(orb, "\(base)-orb-review.png")
            o.waiting(nil)
            o.verified(); o.model.state = .done; await pause(500)
            _ = await capture(orb, "\(base)-orb-done.png")
            o.model.verified = false
            o.update("Working", step: 1, total: nil)
        }
        let live = Driving.shared.live
        await pause(400)
        let settled = await Driving.shared.settle()
        let frame = Driving.shared.frame()
        Log.line("drive rehearsal: live \(live.running), frame \(frame.map { "\($0.width)x\($0.height)" } ?? "none"), signature \(live.signature != nil), still screen settled in \(settled.ms) ms (moved \(settled.moved))")
        if let screen = NSScreen.main {
            let primary = NSScreen.screens.first?.frame.height ?? 0
            let mid = CGPoint(x: screen.frame.midX, y: primary - screen.frame.midY)
            Marks.shared.draw([
                .init(shape: .circle, rect: CGRect(x: mid.x - 60, y: mid.y - 18, width: 120, height: 36), text: "Click this one", color: Marks.color(nil)),
                .init(shape: .box, rect: CGRect(x: mid.x - 220, y: mid.y + 80, width: 440, height: 60), text: nil, color: Marks.color("yellow")),
                .init(shape: .arrow, rect: CGRect(x: mid.x + 160, y: mid.y - 140, width: 80, height: 30), text: "Settings", color: Marks.color("pink")),
            ], seconds: 3)
            await pause(400)
            Log.line("drive rehearsal: marks drawn")
        }
        if let dir = ProcessInfo.processInfo.environment["SHUACREW_GROUND_SET"] {
            let n = await notch.rehearseGroundSet(dir)
            Log.line("drive rehearsal: ground set \(n) controls written to \(dir)")
        }
        Log.line("drive rehearsal: guide \(await notch.rehearseGuide())")
        if ProcessInfo.processInfo.environment["SHUACREW_EYES"] != nil {
            let t = Date()
            let ready = await LocalVision.shared.start()
            Log.line("drive rehearsal: local eyes \(ready ? "started" : "unavailable") in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
            if ready {
                Log.line("drive rehearsal: local eyes \(await notch.rehearseEyes())")
                // An icon by description: not a control name, not written on screen, so only the eyes can find it.
                // Built at run time so the phrase itself is never written on screen (a terminal showing this source would match).
                let phrase = ["the", "Wi" + "-Fi", "symbol,", "top", "right"].joined(separator: " ")
                let r = await notch.rehearseAct("click", ["label": phrase])
                Log.line("drive rehearsal: click by eye → \(r["ok"] as? Bool == true ? "ok" : "not done"): \((r["message"] as? String ?? "").prefix(160))")
                let plain = ["Wi" + "-Fi", "(icon", "in", "the", "menu", "bar)"].joined(separator: " ")
                let r2 = await notch.rehearseAct("click", ["label": plain])
                Log.line("drive rehearsal: click by eye → \(r2["ok"] as? Bool == true ? "ok" : "not done"): \((r2["message"] as? String ?? "").prefix(160))")
            }
        }
        // Local eyes: read the screen on this Mac, then wait for and check text through the real `do` path.
        if let frame = Driving.shared.frame() {
            var t = Date()
            let fast = await ScreenText.read(frame, accurate: false)
            let fastMs = Int(Date().timeIntervalSince(t) * 1000)
            t = Date()
            let careful = await ScreenText.read(frame, accurate: true)
            let carefulMs = Int(Date().timeIntervalSince(t) * 1000)
            Log.line("drive rehearsal: screen text fast \(fast.count) lines in \(fastMs) ms, accurate \(careful.count) lines in \(carefulMs) ms")
            if let sample = careful.map(\.text).first(where: { $0.split(separator: " ").count >= 2 && $0.filter(\.isLetter).count >= 8 && !$0.contains(where: \.isNumber) }) {
                let r = await notch.rehearseAct("do", ["steps": [["do": "wait", "for": sample, "ms": 3000]], "summary": false])
                Log.line("drive rehearsal: wait for “\(sample.prefix(30))” → \((r["message"] as? String ?? "").replacingOccurrences(of: "\n", with: " | "))")
            }
            // Clicking by what's written (dry: everything but the click itself), on text that's really there now.
            if ProcessInfo.processInfo.environment["SHUACREW_CLICK_DRY"] != nil {
                for line in careful.map(\.text).filter({ $0.split(separator: " ").count >= 2 && $0.filter(\.isLetter).count >= 8 && !$0.contains(where: \.isNumber) }).prefix(3) {
                    let words = line.split(separator: " ").prefix(3).joined(separator: " ")
                    let r = await notch.rehearseAct("do", ["steps": [["do": "click", "label": words, "expect": words]], "summary": false])
                    Log.line("drive rehearsal: click “\(words.prefix(30))” → \((r["message"] as? String ?? "").replacingOccurrences(of: "\n", with: " | ").prefix(260))")
                }
            }
            let miss = await notch.rehearseAct("do", ["steps": [["do": "wait", "ms": 50, "expect": "Missing " + UUID().uuidString.prefix(8), "expect_ms": 600], ["do": "wait", "ms": 50]], "summary": false])
            Log.line("drive rehearsal: expect missing text → \((miss["message"] as? String ?? "").replacingOccurrences(of: "\n", with: " | "))")
        }
        // Talking while Shua drives: the hands pause as you speak, and what you said stops the batch.
        let batch = Task { @MainActor in await notch.rehearseAct("do", ["steps": [["do": "wait", "ms": 300], ["do": "wait", "ms": 300], ["do": "wait", "ms": 300]], "summary": false]) }
        await pause(150)
        Driving.shared.hold()
        let heldNow = Driving.shared.held
        await pause(900)
        Driving.shared.abort("the owner spoke to change the job")
        let stopped = await batch.value
        Log.line("drive rehearsal: talk while driving held \(heldNow) → \((stopped["message"] as? String ?? "").replacingOccurrences(of: "\n", with: " | "))")
        Driving.shared.end()
        await pause(500)
        Log.line("drive rehearsal: after end live \(live.running), active \(Driving.shared.active)")
    }

    private static func design(_ notch: NotchController, _ base: String) async {
        let m = notch.model
        let pause = { (ms: Int) async in try? await Task.sleep(for: .milliseconds(ms)) }
        if ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_STOP"] == "drive" { await driveRehearsal(notch, base); Log.line("design snapshots written (drive only)"); exit(0) }
        m.activity = .thinking("Thinking"); await pause(700)
        await shot(notch, "\(base)-live.png")
        m.activity = .idle
        let real = m.playing
        withAnimation(Theme.spring) { m.mode = .peek }; await pause(900)
        await shot(notch, "\(base)-peek.png")
        // As it looks with your pointer on it: the full player, then its More row.
        withAnimation(Theme.spring) { m.peekCompact = false }; await pause(900)
        await shot(notch, "\(base)-peek-full.png")
        withAnimation(Theme.spring) { m.playerMore = true }; await pause(700)
        await shot(notch, "\(base)-peek-more.png")
        m.playerMore = false
        m.playing = nil; await pause(700)
        await shot(notch, "\(base)-peek-idle.png")
        // Touch: a timer you can pause and set, the pinned tiles, the lock card's quick controls.
        _ = notch.startTimer(600, "Tea"); await pause(900)
        await shot(notch, "\(base)-touch-timer.png")
        notch.pauseTimer(); await pause(1200)
        let held = m.timer?.left(at: Date()) ?? 0
        await pause(1200)
        let still = m.timer?.left(at: Date()) ?? -1
        await shot(notch, "\(base)-touch-timer-paused.png")
        notch.setTimer(left: TimerScrub.left(start: held, points: 56)); let scrubbed = m.timer?.left(at: Date()) ?? 0
        notch.pauseTimer(); await pause(1100)
        let running = m.timer?.left(at: Date()) ?? 0
        Log.line("touch rehearsal: paused at \(Int(held)) s, 2.4 s later \(Int(still)) s (\(held == still ? "held" : "MOVED")); dragged 56 pt → \(Int(scrubbed)) s; resumed, 1.1 s later \(String(format: "%.1f", running)) s (\(running < scrubbed && running > scrubbed - 2 ? "counting" : "WRONG")); tiles \(ShelfTile.parse(Prefs.shared.shelf).map(\.rawValue).joined(separator: ","))")
        m.locked = true; await lockShot(m, to: "\(base)-touch-lock.png"); m.locked = false
        _ = notch.startTimer(0, nil); await pause(500)
        // The touch states alone, for a quick look.
        if ProcessInfo.processInfo.environment["SHUACREW_SNAPSHOT_STOP"] == "touch" { await shot(notch, "\(base)-touch-after.png"); Log.line("design snapshots written (touch only)"); exit(0) }
        withAnimation(Theme.spring) { m.mode = .open }; await pause(900)
        await shot(notch, "\(base)-open.png")
        // A mock answer, streamed the way the brain streams it: steps, sources, words, then cards.
        let savedTurns = m.turns
        var turn = NotchModel.Turn(asked: "What changed in Swift 6.2, and what should I read first?")
        turn.looked = true
        withAnimation(Theme.spring) { m.turns = [turn] }
        m.activity = .thinking("Searching the web"); await pause(500)
        await shot(notch, "\(base)-stream-thinking.png")
        let set = { (change: (inout NotchModel.Turn) -> Void) in if let i = m.turns.indices.last { change(&m.turns[i]) } }
        set { $0.steps = ["Searching the web"]; $0.step = "Searching the web" }
        designSources(m, step: 0); await pause(450)
        set { $0.steps.append("Reading a page"); $0.step = "Reading a page" }
        designSources(m, step: 1); await pause(600)
        await shot(notch, "\(base)-stream-research.png")
        let reply = "Swift 6.2 is about **approachable concurrency**: code runs on the main actor by default, so most data-race errors go away.\n\n- `@concurrent` moves work off the main actor when you ask\n- `InlineArray` and `Span` for fast, safe memory\n- Start with [the release post](https://www.swift.org/blog/swift-6.2-released/)"
        var sent = ""
        for (n, ch) in reply.enumerated() {
            sent.append(ch)
            if n % 6 == 0 { let s = sent; set { $0.reply = s; $0.step = nil }; await pause(16) }
            if n == 90 { await shot(notch, "\(base)-stream-mid.png") }
        }
        set { $0.reply = reply }
        await pause(500)
        if let card = AnswerCard(["kind": "links", "title": "Read first", "items": [
            ["title": "Swift 6.2 Released", "detail": "swift.org · the official tour", "url": "https://www.swift.org/blog/swift-6.2-released/"],
            ["title": "Approachable Concurrency", "detail": "The vision document", "url": "https://github.com/swiftlang/swift-evolution"],
            ["title": "What's new in Swift", "detail": "WWDC session", "url": "https://developer.apple.com/videos/"]],
            "actions": [["label": "Summarize the post", "ask": "Summarize it"], ["label": "Copy links", "copy": "x"]]]) {
            withAnimation(Theme.spring) { set { $0.cards.append(card) } }
        }
        await pause(350)
        await shot(notch, "\(base)-stream-card-in.png")
        set { t in
            t.done = true; t.ms = 4200
            for link in Source.links(in: t.reply) {
                if let at = t.sources.firstIndex(where: { $0.id == link.id }) { t.sources[at].title = link.title } else { t.sources.append(link) }
            }
        }
        m.activity = .idle
        await pause(4500)
        await shot(notch, "\(base)-stream-done.png")
        // Shua's home: the orb and its chat with the same finished answer, then empty.
        if OrbHome.enabled {
            OrbHome.shared.showChat(focus: false); try? await Task.sleep(for: .milliseconds(900))
            let w = OrbHome.shared.windowNumbers
            if let o = w.orb { _ = await capture(Int(o), "\(base)-home-orb.png") }
            if let c = w.chat { _ = await capture(Int(c), "\(base)-home-chat.png") }
            let kept = m.turns
            m.turns = []; try? await Task.sleep(for: .milliseconds(600))
            if let c = w.chat { _ = await capture(Int(c), "\(base)-home-chat-empty.png") }
            m.turns = kept
            OrbHome.shared.hideChat()
            // The caption beside the orb: live words while you talk, then the final reading.
            try? await Task.sleep(for: .milliseconds(400))
            m.activity = .listening; try? await Task.sleep(for: .milliseconds(500))
            m.heard = "Open my Downloads and find the invoice from"; try? await Task.sleep(for: .milliseconds(900))
            if let c = OrbHome.shared.windowNumbers.caption { _ = await capture(Int(c), "\(base)-home-caption-live.png") }
            m.turns.append(NotchModel.Turn(asked: "Open my Downloads and find the invoice from Figma"))
            m.activity = .thinking(""); try? await Task.sleep(for: .milliseconds(1100))
            if let c = OrbHome.shared.windowNumbers.caption { _ = await capture(Int(c), "\(base)-home-caption-final.png") }
            // Then what Shua is doing: the step it's on, with the orb working.
            try? await Task.sleep(for: .milliseconds(900))
            if let i = m.turns.indices.last { m.turns[i].steps = ["Opening Downloads", "Searching for Figma"]; m.turns[i].step = "Searching for Figma" }
            try? await Task.sleep(for: .milliseconds(700))
            if let c = OrbHome.shared.windowNumbers.caption { _ = await capture(Int(c), "\(base)-home-caption-working.png") }
            if let o = OrbHome.shared.windowNumbers.orb { _ = await capture(Int(o), "\(base)-home-orb-working.png") }
            m.turns.removeLast(); m.activity = .idle; m.heard = ""
            Log.line("home snapshots written")
        }
        var ask = NotchModel.Turn(asked: "Clear my Downloads folder")
        ask.steps = ["Looking in Downloads"]
        ask.confirm = .init(id: "design", reason: "move 42 files to the Trash", detail: "~/Downloads/*  →  Trash")
        withAnimation(Theme.spring) { m.turns = [ask] }
        await pause(1000)
        await shot(notch, "\(base)-confirm.png")
        // Agent craft: the plan before a job (edited, then running), a confirm with a second opinion, the end check,
        // a rule learned from a no, and "watch me". The same model paths the brain's events take.
        if let i = m.turns.indices.last { m.turns[i].confirm?.opinion = .init(risk: "medium", note: "This empties the whole folder, including 3 files from today. Check those first.") }
        await pause(700)
        await shot(notch, "\(base)-agent-opinion.png")
        var job = NotchModel.Turn(asked: "File this month's receipts")
        job.reply = "Here's the plan."
        job.plan = PlanEdit(["Open Mail and find this month's receipts", "Save each PDF to Documents/Taxes", "Rename them by date and shop", "Add the totals to the Receipts sheet"])
        job.planID = "design"; job.planTitle = "File this month's receipts"
        withAnimation(Theme.spring) { m.turns = [job] }
        m.planDeadline = Date().addingTimeInterval(6)
        await pause(900)
        await shot(notch, "\(base)-agent-plan.png")
        m.editPlan { $0.toggle(3) }
        m.editPlan { $0.moveUp(2) }
        let edited = m.turns.last?.plan?.result ?? []
        await pause(700)
        await shot(notch, "\(base)-agent-plan-edited.png")
        m.decidePlan(true)
        if let i = m.turns.indices.last { m.turns[i].progress = (2, 3) }
        await pause(700)
        await shot(notch, "\(base)-agent-plan-running.png")
        let locked = m.turns.last?.planLocked ?? false
        if let i = m.turns.indices.last {
            m.turns[i].reply = "Filed 6 receipts."; m.turns[i].done = true; m.turns[i].progress = (4, 3)
            m.turns[i].check = .init(ok: true, saw: "Documents/Taxes has 6 new PDFs named by date; the sheet was left alone as you asked.", missed: "")
            m.turns[i].lesson = "I'll ask you in words before I delete files again."
        }
        await pause(800)
        await shot(notch, "\(base)-agent-check.png")
        Teach.shared.start()
        let dot = m.watching
        Teach.shared.rehearse(.app("Mail")); Teach.shared.rehearse(.click(label: "Download", role: "button")); Teach.shared.rehearse(.typed(9))
        withAnimation(Theme.spring) { m.turns = []; m.mode = .rest }
        await pause(800)
        await shot(notch, "\(base)-agent-watching.png")
        let taught = Teach.shared.stop()
        Log.line("agent rehearsal: plan edited to \(edited.count) of 4 steps in a new order \(edited.dropFirst().first?.hasPrefix("Rename") == true), locked after go \(locked), watching dot \(dot) then off \(!m.watching), taught steps kept \(taught.count) (typing kept as a count only: \(taught.contains { $0.hasPrefix("Typed") }))")
        withAnimation(Theme.spring) { m.mode = .open }
        await pause(500)
        var cards = NotchModel.Turn(asked: "How's my week looking?")
        cards.reply = "Busy start, quiet Friday."
        cards.done = true
        for raw: [String: Any] in [
            ["kind": "stats", "title": "This week", "items": [["title": "Meetings", "value": "9"], ["title": "Focus", "value": "11h"], ["title": "Tasks", "value": "14"], ["title": "Done", "value": "6"]]],
            ["kind": "progress", "title": "Goals", "items": [["title": "CKA labs", "progress": 0.7], ["title": "Ship the notch", "progress": 0.9]]],
        ] { if let c = AnswerCard(raw) { cards.cards.append(c) } }
        withAnimation(Theme.spring) { m.turns = [cards] }
        await pause(1500)
        await shot(notch, "\(base)-cards.png")
        // Real pictures: each tile is fetched from the page it links to, the way a searched answer's card is.
        var seen = NotchModel.Turn(asked: "Show me the new MacBook Pro and iPad")
        seen.reply = "Here they are."
        seen.done = true
        if let c = AnswerCard(["kind": "images", "title": "From Apple", "items": [
            ["title": "MacBook Pro", "detail": "apple.com", "url": "https://www.apple.com/macbook-pro/"],
            ["title": "iPad Pro", "detail": "apple.com", "url": "https://www.apple.com/ipad-pro/"],
            ["title": "Swift", "detail": "swift.org", "url": "https://www.swift.org/"],
            ["title": "No picture", "detail": "example.org", "url": "https://example.org/"]]]) { seen.cards.append(c) }
        withAnimation(Theme.spring) { m.turns = [seen] }
        await pause(5000)
        await shot(notch, "\(base)-pictures.png")
        // The unlock offer, under the wake glance.
        withAnimation(Theme.spring) { m.turns = []; m.mode = .rest }
        await pause(500)
        m.offer = UnlockOffers.pick(.init(now: Date(), awayMinutes: 45, shownToday: 0, lastWork: ("Xcode", "NotchViews.swift — ShuaCrew", 38)))
        m.wakeGlance = true
        withAnimation(Theme.island) { m.mode = .peek }
        await pause(900)
        await shot(notch, "\(base)-offer.png")
        m.offer = nil; m.wakeGlance = false
        withAnimation(Theme.spring) { m.mode = .rest }
        await pause(400)
        // Moods: each face, resting in the ear and in the open header.
        withAnimation(Theme.spring) { m.turns = []; m.mode = .open }
        await pause(700)
        for mood in Mood.allCases {
            notch.heldMood = mood
            await pause(700)
            await shot(notch, "\(base)-mood-\(mood.rawValue).png")
        }
        notch.heldMood = .proud
        withAnimation(Theme.spring) { m.mode = .rest }
        await pause(800)
        await shot(notch, "\(base)-mood-rest-proud.png")
        // Confetti, mid-fall.
        notch.celebrate(force: true) // a Focus would keep it quiet; the snapshot needs to see it
        let began = m.confetti != nil
        await pause(650)
        await shot(notch, "\(base)-confetti.png")
        await pause(1600)
        Log.line("confetti rehearsal: burst began \(began), ended and its timeline stopped \(m.confetti == nil), Focus on now \(FocusWatch.shared.tint != nil)")
        notch.heldMood = nil
        await pause(300)
        // The sleep timer, rehearsed: set for the end of a made-up song, never pausing your real music.
        notch.sleepMusic(.minutes(15), rehearsal: true)
        let sleeping = m.sleepUntil.map { $0.timeIntervalSinceNow > 890 } ?? false
        notch.sleepMusic(nil)
        Log.line("media rehearsal: sleep timer set \(sleeping) and cleared \(m.sleepUntil == nil); long audio skips by seconds \(MediaSmart.skip(duration: 3600) != .tracks)")
        // Pet eyes: the same tick the timer runs, with a made-up pointer and stillness (yours isn't read or moved).
        notch.heldMood = nil
        withAnimation(Theme.spring) { m.turns = []; m.mode = .rest }
        await pause(500)
        let mid = NSScreen.main?.frame.midX ?? 700
        let wasActivity = m.activity
        m.activity = .idle
        notch.petTick(idle: 2, pointer: mid + 5000)
        let right = m.lookX
        await pause(500)
        await shot(notch, "\(base)-pet-watching.png")
        notch.petTick(idle: 2, pointer: mid - 5000)
        let left = m.lookX
        notch.petTick(idle: 400, pointer: mid)
        await pause(600)
        let asleep = notch.pet == .asleep && m.mode == .rest && m.mood == .sleepy
        await shot(notch, "\(base)-pet-asleep.png")
        notch.petTick(idle: 1, pointer: mid)
        m.activity = wasActivity
        Log.line("pet rehearsal (activity was \(wasActivity), locked \(m.locked)): looks right \(right > 0.9), looks left \(left < -0.9), dozes after five still minutes \(asleep), wakes on a move \(notch.pet == .watching); soundtrack reads your work as \(Soundtrack.shared.kind.rawValue) (nothing played)")
        // The overnight shift's morning sheet, made up.
        if let card = AnswerCard(["kind": "brief", "title": "While you slept", "subtitle": "2 done · 1 waiting for your yes", "items": [
            ["title": "Sort my Downloads folder", "detail": "Waiting for your yes: delete files · Sorted 214 files into 6 folders.", "symbol": "hand.raised.fill"],
            ["title": "Research standing desks under $600", "detail": "Compared 5 desks; the notes are in Documents/Desks.md.", "symbol": "checkmark.seal.fill"]]]) {
            let was = notch.frozen; notch.frozen = true
            _ = notch.showSheet(card, force: true)
            await pause(1100)
            await shot(notch, "\(base)-night.png")
            m.dismissBrief()
            notch.frozen = was
            await pause(500)
        }
        // The evening review, with a made-up day (your real tally is never photographed).
        var mock = DayTally(day: "x")
        mock.add(app: "Xcode", seconds: 3 * 3600 + 20 * 60, day: "x"); mock.add(app: "Safari", seconds: 70 * 60, day: "x"); mock.add(app: "Figma", seconds: 40 * 60, day: "x")
        if let card = DayLog.shared.card(mock, asks: 14, tomorrow: "Dentist at 9:00", streak: 5, trophies: ["Three in a row"]) {
            let was = notch.frozen; notch.frozen = true
            _ = notch.showSheet(card, force: true)
            await pause(1100)
            await shot(notch, "\(base)-day.png")
            m.dismissBrief()
            notch.frozen = was
            await pause(500)
        }
        // Out of the way: Shua's own answer leaves the keyboard alone, and tucks into the notch when you type on.
        m.playing = nil
        Log.line(await notch.rehearseOutOfWay { name in await shot(notch, "\(base)-\(name).png") })
        await pause(500)
        withAnimation(Theme.spring) { m.turns = savedTurns; m.mode = .rest }
        m.playing = real
        await pause(600)
        for page in [SettingsPage.home, .chats, .brain, .general, .shua, .senses, .knowledge, .notch, .playing, .lock, .dock, .power, .permissions, .about] {
            let n = SettingsWindow.shared.snapshotWindow(page)
            await pause(900)
            for _ in 1...3 { if await capture(n, "\(base)-settings-\(page.rawValue).png") { break }; await pause(400) }
        }
        // The app at half a screen's width (the sidebar folds to icons), with a made-up conversation on Home.
        m.turns = [.init(asked: "Make the notch a bit bigger and turn the lyrics on", reply: "Done. The notch is one size up and lyrics are on under the player.", done: true)]
        let narrow = SettingsWindow.shared.snapshotWindow(.home, width: 700)
        await pause(900)
        for _ in 1...3 { if await capture(narrow, "\(base)-app-narrow.png") { break }; await pause(400) }
        let wide = SettingsWindow.shared.snapshotWindow(.home, width: 1280)
        await pause(900)
        for _ in 1...3 { if await capture(wide, "\(base)-app-wide.png") { break }; await pause(400) }
        Log.line("app rehearsal: related pages \(SettingsPage.related(to: m.turns.last?.asked ?? "").map(\.rawValue)); window resizable \(NSApp.windows.contains { $0.styleMask.contains(.resizable) && $0.collectionBehavior.contains(.fullScreenAllowsTiling) })")
        // Chats with the latest exchange live, drawn by the notch's own view: the two should read as one surface.
        var chatTurn = NotchModel.Turn(asked: "Compare SQLite and Postgres for a single-user Mac app", reply: "**SQLite**, for one person on one Mac.\n\n- No server to run or update: the database is one file\n- Fast enough for millions of rows\n- Move to Postgres only when several machines must write at once", done: true)
        chatTurn.tier = "deep"; chatTurn.spoken = true
        chatTurn.steps = ["Searching the web", "Reading a page"]
        chatTurn.sources = [.init(kind: .search, value: "sqlite vs postgres desktop app"), .init(kind: .page, value: "https://sqlite.org/whentouse.html", title: "When to use SQLite")]
        m.turns = [chatTurn]; m.activity = .idle
        let chat = SettingsWindow.shared.snapshotWindow(.chats)
        await pause(900)
        for _ in 1...3 { if await capture(chat, "\(base)-chats-live.png") { break }; await pause(400) }
        m.turns = []
        // The new glances, with made-up values (your battery, calendar and week are not photographed).
        SettingsWindow.shared.hide()
        for a in [LiveActivity(id: "battery", symbol: "battery.25", title: "Battery at 20%", detail: "Plug in soon", short: "20%", progress: 0.2, tint: .orange),
                  LiveActivity(id: "headphones", symbol: "airpodspro", title: "Shua Airpods", detail: "L 80% · R 85% · Case 60%", short: "80%", tint: .teal),
                  LiveActivity(id: "meeting", symbol: "video.fill", title: "Design review", detail: "Started 3:00 PM", short: "12m", tint: .green)] { notch.showActivity(a) }
        let wasPlaying = m.playing; m.playing = nil
        notch.set(.peek)
        await pause(900)
        await shot(notch, "\(base)-glances.png")
        for id in ["battery", "headphones", "meeting"] { notch.endActivity(id) }
        notch.showActivity(LiveActivity(id: "handoff", symbol: "iphone", title: "From your iPhone", detail: "Table for 4 at 8, Friday", short: "Ask", tint: .indigo, ask: "x"))
        notch.showActivity(LiveActivity(id: "rain", symbol: "cloud.rain.fill", title: "Take an umbrella", detail: "70% chance of rain around Dentist", short: "70%", tint: .blue))
        await pause(900)
        await shot(notch, "\(base)-glances-2.png")
        notch.endActivity("handoff"); notch.endActivity("rain")
        m.playing = wasPlaying
        let days = [WeekWrap.Day(date: "a", seconds: ["Xcode": 41_000, "Safari": 16_000, "Figma": 9_000], asks: 46, songs: Array(repeating: "Lo Mein — Lil Uzi Vert", count: 31))]
        if let card = Glances.shared.weekCard(days, streak: 5) {
            let was = notch.frozen; notch.frozen = true
            _ = notch.showSheet(card, force: true); await pause(1100); await shot(notch, "\(base)-week.png"); m.dismissBrief()
            if let day = AnswerCard(["kind": "brief", "title": "Rest of today", "subtitle": "Thursday, 10 December", "items": [
                ["title": "Design review", "detail": "3:00 – 3:30 PM · Zoom", "symbol": "record.circle"], ["title": "Dentist", "detail": "5:15 – 6:00 PM · High St", "symbol": "calendar"]]]) {
                await pause(500); _ = notch.showSheet(day, force: true); await pause(1100); await shot(notch, "\(base)-day-plan.png"); m.dismissBrief()
                await pause(500); _ = notch.showTips(); await pause(1100); await shot(notch, "\(base)-tips.png"); m.dismissBrief()
            }
            notch.frozen = was; await pause(400)
        }
        let dry = NSTemporaryDirectory() + "shua-note-dry.html"
        setenv("SHUACREW_NOTE_DRY", dry, 1)
        let noted = await QuickNote.save("Landlord called about the boiler")
        unsetenv("SHUACREW_NOTE_DRY")
        let guestSaid = notch.setGuest(true); let hidEye = !m.eye
        await pause(300)
        notch.openPanel(.nudge); await pause(700); await shot(notch, "\(base)-guest.png")
        notch.setGuest(false); notch.close(); await pause(400)
        Log.line("ideas rehearsal: note \(noted ?? "failed") (\((try? String(contentsOfFile: dry, encoding: .utf8))?.contains("Landlord") == true)); guest on \(guestSaid.hasPrefix("Guest mode is on")), eye off \(hidEye), back \(!m.guest && !Guest.on); day card \(DayPlan.card() != nil); browser video \(SparkHands.browserRunning() ? "browser open" : "no browser") (not read)")
        // Shua's own cursor, on a made-up button: nothing is clicked and your pointer isn't touched.
        let ghost = await GhostHands.shared.demo()
        await pause(250)
        _ = await capture(ghost, "\(base)-cursor.png")
        await driveRehearsal(notch, base)
        Log.line(Desk.rehearse())
        Log.line(await ScreenRewind.shared.rehearse())
        SettingsWindow.shared.hide()
        Log.line("design snapshots written to \(base)-*.png")
    }

    /// The mock answer's research trail (filled in once the sources row exists).
    private static func designSources(_ m: NotchModel, step: Int) {
        guard let i = m.turns.indices.last else { return }
        let add: [Source] = step == 0 ? [Source(kind: .search, value: "Swift 6.2 release notes")]
            : [Source(kind: .page, value: "https://www.swift.org/blog/swift-6.2-released/"), Source(kind: .page, value: "https://developer.apple.com/videos/play/wwdc2025/245/")]
        withAnimation(Theme.liquid) { m.turns[i].sources.append(contentsOf: add) }
    }

    private static func lockShot(_ m: NotchModel, to file: String) async {
        let lock = LockModel()
        lock.battery = Battery.read()
        lock.next = NextEvent.read()
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        let host = NSHostingView(rootView: LockCard(model: lock, notch: m))
        host.sizingOptions = []
        panel.contentView = host
        let screen = NSScreen.main ?? NSScreen.screens[0]
        panel.setFrame(NSRect(x: screen.frame.midX - (LockCard.width + 40) / 2, y: screen.frame.midY - 380, width: LockCard.width + 40, height: 760), display: true)
        panel.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(900))
        for _ in 1...3 { if await capture(panel.windowNumber, file) { break }; try? await Task.sleep(for: .milliseconds(500)) }
        panel.orderOut(nil)
    }

    /// Layout proof: the notch drawn at its exact size over a mock menu bar, with the camera housing marked in red
    /// outline, so you can see what sits beside the camera and what would hide behind it.
    static func renderFit(_ m: NotchModel, to file: String) {
        let size = m.size
        let canvas = CGSize(width: max(size.width + 80, 560), height: size.height + 50)
        let view = ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.55, green: 0.62, blue: 0.75), Color(red: 0.32, green: 0.36, blue: 0.48)], startPoint: .top, endPoint: .bottom)
            Rectangle().fill(Color.white.opacity(0.35)).frame(height: m.notch.height)
            NotchView(m: m).frame(width: canvas.width, height: canvas.height)
            UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                .stroke(Color.red.opacity(0.85), lineWidth: 1)
                .frame(width: m.notch.width, height: m.notch.height)
        }
        .frame(width: canvas.width, height: canvas.height)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        if let cg = renderer.cgImage { try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file)) }
    }

    static func snap(_ notch: NotchController, _ file: String) async { await shot(notch, file) }

    private static func shot(_ notch: NotchController, _ file: String) async {
        renderFit(notch.model, to: file.replacingOccurrences(of: "notch-", with: "fit-"))
        Log.line("shot \((file as NSString).lastPathComponent) mode=\(notch.model.mode) size=\(notch.model.size)")
        for attempt in 1...3 {
            if await capture(notch.windowNumber, file) { return }
            Log.line("snapshot retry \(attempt) for \((file as NSString).lastPathComponent)")
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private static func capture(_ windowNumber: Int, _ file: String) async -> Bool {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let window = content.windows.first(where: { Int($0.windowID) == windowNumber }) else { Log.line("snapshot: notch window not found"); return false }
            // Only the notch's own window (ScreenCaptureKit crops it to what's drawn, so the shape sits at the image's
            // edge; where it sits on screen is the panel frame logged above).
            let config = SCStreamConfiguration()
            config.width = Int(window.frame.width * 2); config.height = Int(window.frame.height * 2)
            config.ignoreShadowsSingleWindow = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
            return true
        } catch {
            Log.line("snapshot failed: \(error.localizedDescription)")
            return false
        }
    }

}
