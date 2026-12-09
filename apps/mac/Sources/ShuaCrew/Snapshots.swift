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
        try? await Task.sleep(for: .seconds(2))
        await shot(notch, "\(base)-rest.png")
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
        notch.ask(question, spoken: false)
        while m.turns.last?.done != true, Date().timeIntervalSince(started) < 60 { try? await Task.sleep(for: .milliseconds(200)) }
        try? await Task.sleep(for: .milliseconds(600))
        await shot(notch, "\(base)-chat.png")
        let turn = m.turns.last
        let report = "asked: \(question)\nreply: \(turn?.reply ?? "")\nsteps: \(turn?.steps ?? [])\nfailed: \(turn?.failed ?? "-")\nms: \(turn?.ms ?? -1)\nwall: \(Int(Date().timeIntervalSince(started) * 1000))\n"
        try? report.write(toFile: "\(base)-chat.txt", atomically: true, encoding: .utf8)
        renderLockCard(m, to: "\(base)-lock.png")
        withAnimation(Theme.spring) { m.mode = .rest }
        Log.line("snapshots written to \(base)-*.png")
    }

    private static func shot(_ notch: NotchController, _ file: String) async {
        for attempt in 1...3 {
            if await capture(notch, file) { return }
            Log.line("snapshot retry \(attempt) for \((file as NSString).lastPathComponent)")
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private static func capture(_ notch: NotchController, _ file: String) async -> Bool {
        Log.line("shot \((file as NSString).lastPathComponent) mode=\(notch.model.mode) size=\(notch.model.size) \(notch.geometry)")
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let window = content.windows.first(where: { Int($0.windowID) == notch.windowNumber }) else { Log.line("snapshot: notch window not found"); return false }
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

    private static func renderLockCard(_ notch: NotchModel, to file: String) {
        let lock = LockModel()
        lock.battery = Battery.read()
        lock.next = NextEvent.read()
        let view = LockCard(model: lock, notch: notch) { _ in }
            .frame(width: 440, height: 210)
            .background(LinearGradient(colors: [Color(red: 0.15, green: 0.2, blue: 0.35), Color(red: 0.35, green: 0.2, blue: 0.3)], startPoint: .top, endPoint: .bottom))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
        }
    }
}
