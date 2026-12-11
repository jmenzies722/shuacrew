import AppKit
import SwiftUI

/// The newer notch states, captured in the model only (nothing is asked, played, typed or changed on the Mac).
@MainActor
extension Snapshots {
    static func features(_ notch: NotchController, _ base: String) async {
        let m = notch.model
        // SHUACREW_EARS_ONLY=1: just the talking-over rehearsal (Shua says SHUACREW_EARS_LINE aloud with its ears open).
        if ProcessInfo.processInfo.environment["SHUACREW_EARS_ONLY"] != nil {
            try? await Task.sleep(for: .seconds(6))
            Log.line(await notch.rehearseEars())
            Log.line("ears only: done")
            exit(0)
        }
        // Your voice for the wave: a made-up level that rises and falls like speech.
        let fake = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { _ in
            let t = Date.timeIntervalSinceReferenceDate
            Task { @MainActor in VoiceWave.shared.push(Float(0.04 + 0.03 * sin(t * 7) + 0.02 * sin(t * 13.3))) }
        }
        defer { fake.invalidate() }
        // Summoned by voice: the island, empty, then filling with words.
        m.listenStarted = Date().addingTimeInterval(-3)
        m.heard = ""
        m.activity = .listening
        withAnimation(Theme.island) { m.mode = .listen }
        try? await Task.sleep(for: .milliseconds(900))
        await snap(notch, "\(base)-listen-empty.png")
        let words = "Hey Shua, what's on my calendar this afternoon, and can you move my three o'clock to tomorrow morning"
        var said = ""
        for w in words.split(separator: " ") {
            said += (said.isEmpty ? "" : " ") + w
            m.heard = said
            try? await Task.sleep(for: .milliseconds(110))
            if said.count == 34 || said.count == 35 { await snap(notch, "\(base)-listen-words.png") }
        }
        try? await Task.sleep(for: .milliseconds(500))
        await snap(notch, "\(base)-listen-long.png")
        // Dictating into the front app, then polishing, then typed.
        let front = NSWorkspace.shared.frontmostApplication
        m.heard = ""
        m.dictating = .init(app: front?.localizedName ?? "Notes", icon: front?.icon)
        try? await Task.sleep(for: .milliseconds(700))
        await snap(notch, "\(base)-dictate-empty.png")
        m.heard = "Sounds good, I'll send the deck over tonight"
        try? await Task.sleep(for: .milliseconds(900))
        await snap(notch, "\(base)-dictate-words.png")
        m.dictating?.phase = .refining
        try? await Task.sleep(for: .milliseconds(500))
        await snap(notch, "\(base)-dictate-refining.png")
        m.activity = .idle
        m.dictating?.phase = .pasted
        try? await Task.sleep(for: .milliseconds(700))
        await snap(notch, "\(base)-dictate-pasted.png")
        m.dictating = nil; m.heard = ""; m.listenStarted = nil
        withAnimation(Theme.island) { m.mode = .rest }
        try? await Task.sleep(for: .milliseconds(600))
        await moreFeatures(notch, base)
        Log.line("feature snapshots written to \(base)-*.png")
    }
}

@MainActor
extension Snapshots {
    /// Filled in as more notch features land.
    static func moreFeatures(_ notch: NotchController, _ base: String) async {
        let m = notch.model
        func pause(_ ms: Int = 800) async { try? await Task.sleep(for: .milliseconds(ms)) }
        // Peek on wake: the time, the battery, what's next.
        withAnimation(Theme.island) { m.wakeGlance = true; m.mode = .peek }
        await pause(1000)
        await snap(notch, "\(base)-wake.png")
        withAnimation(Theme.island) { m.wakeGlance = false; m.mode = .rest }
        await pause(500)
        // The morning brief sheet.
        let brief = AnswerCard(["kind": "brief", "title": "Good morning", "subtitle": "Thursday, 10 December", "items": [
            ["title": "Sunny, 14°", "detail": "Light wind, dry all day", "symbol": "sun.max.fill"],
            ["title": "Design review at 10:00", "detail": "Zoom · 45 min", "symbol": "calendar"],
            ["title": "3 emails worth a look", "detail": "Landlord, GitHub, the bank", "symbol": "envelope.fill"],
            ["title": "Today's focus", "detail": "Ship the notch update", "symbol": "scope"],
        ]])
        withAnimation(Theme.island) { m.brief = brief; m.mode = .peek }
        await pause(1000)
        await snap(notch, "\(base)-brief.png")
        withAnimation(Theme.island) { m.brief = nil; m.mode = .rest }
        await pause(500)
        // Live Activities: a download in the ears, then a flight and a match while peeking.
        notch.showActivity(LiveActivity(id: "snap:dl", symbol: "arrow.down.circle.fill", title: "Xcode_27.dmg", detail: "4.1 GB of 6.6 GB · 38 MB/s · 1m left", short: "62%", progress: 0.62, tint: .blue))
        await pause(900)
        await snap(notch, "\(base)-live-rest.png")
        notch.showActivity(LiveActivity(id: "snap:flight", symbol: "airplane", title: "BA287 to San Francisco", detail: "Boards 14:25 · Gate B32", short: "14:25", progress: 0.1, tint: .indigo))
        notch.showActivity(LiveActivity(id: "snap:match", symbol: "soccerball", title: "Arsenal v Chelsea", detail: "62′ · Saka 2′, Palmer 40′, Ødegaard 58′", short: "2–1", progress: 0.69, tint: .red))
        withAnimation(Theme.island) { m.mode = .peek }
        await pause(1000)
        await snap(notch, "\(base)-live-peek.png")
        withAnimation(Theme.island) { m.mode = .rest }
        for id in ["snap:dl", "snap:flight", "snap:match"] { notch.endActivity(id) }
        await pause(500)
        // Shows its work: step 3 of 7 in a longer task.
        var turn = NotchModel.Turn(asked: "Tidy my Desktop into folders by type")
        turn.steps = ["Looking at your Desktop", "Making folders", "Moving screenshots"]
        turn.step = "Moving screenshots"
        turn.progress = (3, 7)
        m.turns = [turn]
        m.activity = .thinking("Moving screenshots")
        withAnimation(Theme.spring) { m.mode = .open }
        await pause(1000)
        await snap(notch, "\(base)-steps.png")
        // The wave beside the status while Shua talks, open and peeking; then Shua's real voice, to prove its level
        // reaches the bars (one short sentence, out loud).
        m.turns = [NotchModel.Turn(asked: "What's the weather?")]
        m.activity = .speaking; m.level = 0.55
        await pause(500); await snap(notch, "\(base)-speaking-open.png")
        withAnimation(Theme.spring) { m.mode = .peek }
        await pause(700); await snap(notch, "\(base)-speaking-peek.png")
        m.activity = .idle; m.level = 0
        withAnimation(Theme.spring) { m.mode = .rest }
        await pause(500)
        let heard = await notch.waveCheck()
        Log.line("wave rehearsal: speaking state seen \(heard.spoke), loudest voice level \(String(format: "%.2f", heard.loudest)), ear showed bars \(heard.live)")
        await snap(notch, "\(base)-speaking-real.png")
        await notch.micCheck()
        Log.line(await notch.rehearseEars())
        Log.line(await notch.rehearseMinimal { name in await snap(notch, "\(base)-\(name).png") })
        m.activity = .idle
        // The clipboard history (whatever you've copied since launch; memory only).
        m.turns = []
        withAnimation(Theme.spring) { m.showClips = true }
        await pause(900)
        await snap(notch, "\(base)-clips.png")
        withAnimation(Theme.spring) { m.showClips = false; m.mode = .rest }
        await pause(500)
    }
}
