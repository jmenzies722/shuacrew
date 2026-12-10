import AppKit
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
        while m.turns.last?.done != true, Date().timeIntervalSince(started) < 60 { try? await Task.sleep(for: .milliseconds(200)) }
        try? await Task.sleep(for: .milliseconds(600))
        await shot(notch, "\(base)-chat.png")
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
        for page in [SettingsPage.home, .chats, .general, .shua, .senses, .knowledge, .notch, .playing, .lock, .permissions] {
            let n = SettingsWindow.shared.snapshotWindow(page)
            try? await Task.sleep(for: .milliseconds(700))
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
        panel.setFrame(NSRect(x: screen.frame.midX - (LockCard.width + 40) / 2, y: screen.frame.midY - 220, width: LockCard.width + 40, height: 520), display: true)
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
