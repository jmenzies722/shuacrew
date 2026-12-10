import AppKit
import SwiftUI

/// Counts dropped frames on the main thread. A display link fires once per screen refresh on the main run loop; when
/// SwiftUI layout or drawing holds the main thread past a refresh, the gap between two callbacks grows, and every
/// whole refresh that fits in the gap is a frame the notch didn't draw.
@MainActor
final class FrameMeter: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private(set) var gaps: [Double] = []
    private(set) var refresh = 1.0 / 60

    func start() {
        guard let screen = NSScreen.main else { return }
        refresh = screen.minimumRefreshInterval > 0 ? screen.minimumRefreshInterval : 1.0 / 60
        gaps = []; last = 0; cpuAtStart = Self.cpuSeconds()
        let l = screen.displayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0 { gaps.append(now - last) }
        last = now
    }

    struct Report { var frames: Int; var dropped: Int; var worstMs: Double; var p95Ms: Double; var refreshMs: Double; var seconds: Double; var cpu: Double }
    private var cpuAtStart = 0.0

    /// Processor seconds this app has used so far (all threads).
    private static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    func stop() -> Report {
        link?.invalidate(); link = nil
        let sorted = gaps.sorted()
        // Counted against the screen's own refresh (8.3 ms on a 120 Hz display), not the pace the app managed.
        let usual = refresh
        let dropped = gaps.reduce(0) { $0 + max(0, Int(($1 / usual).rounded()) - 1) }
        return Report(frames: gaps.count, dropped: dropped, worstMs: (sorted.last ?? 0) * 1000,
                      p95Ms: (sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]) * 1000,
                      refreshMs: usual * 1000, seconds: gaps.reduce(0, +), cpu: Self.cpuSeconds() - cpuAtStart)
    }

    /// SHUACREW_FRAMES=<file> (with SHUACREW_NOTCH_SNAPSHOT set, so hotkeys, the mic and nudges stay off): stream a long mock answer into the real notch (no brain, nothing changed on the Mac)
    /// and write how many frames were dropped while it streamed, while the card came in, and while it settled.
    static func run(_ notch: NotchController, to path: String) async {
        let m = notch.model
        notch.frozen = true
        defer { notch.frozen = false }
        let pause = { (ms: Int) async in try? await Task.sleep(for: .milliseconds(ms)) }
        await pause(2000)
        withAnimation(Theme.spring) { m.mode = .open }
        await pause(1200)
        var turn = NotchModel.Turn(asked: "What changed in Swift 6.2, and what should I read first?")
        turn.looked = true
        withAnimation(Theme.spring) { m.turns = [turn] }
        let set = { (change: (inout NotchModel.Turn) -> Void) in if let i = m.turns.indices.last { change(&m.turns[i]) } }
        let para = "Swift 6.2 is about **approachable concurrency**: code runs on the main actor by default, so most data-race errors go away. `@concurrent` moves work off the main actor when you ask, and `InlineArray` and `Span` give fast, safe memory. Start with [the release post](https://www.swift.org/blog/swift-6.2-released/).\n\n"
        let reply = String(repeating: para, count: 5)
        let meter = FrameMeter()
        var lines = ["| Stage | Seconds | Frames drawn | Dropped | Worst gap | 95th gap | Processor |", "|---|---|---|---|---|---|---|"]
        let row = { (name: String, r: Report) in
            lines.append("| \(name) | \(String(format: "%.1f", r.seconds)) | \(r.frames) of \(r.frames + r.dropped) | \(r.dropped) | \(String(format: "%.0f", r.worstMs)) ms | \(String(format: "%.0f", r.p95Ms)) ms | \(String(format: "%.0f", r.cpu / max(r.seconds, 0.01) * 100))% |")
        }
        meter.start()
        // Fed the way the brain's words are: small pieces, about 60 a second, through the app's own path.
        var piece = ""
        for (n, ch) in reply.enumerated() {
            piece.append(ch)
            if n % 6 == 5 { notch.feed(piece); piece = ""; await pause(16) }
        }
        notch.feed(piece); notch.flushReply()
        // SHUACREW_FRAMES_GAP=<ms>: how long after the last words the card arrives (the card stage is sensitive to it).
        await pause(Int(ProcessInfo.processInfo.environment["SHUACREW_FRAMES_GAP"] ?? "") ?? 600)
        row("Streaming \(reply.count) characters", meter.stop())
        meter.start()
        if let card = AnswerCard(["kind": "links", "title": "Read first", "items": [
            ["title": "Swift 6.2 Released", "detail": "swift.org", "url": "https://www.swift.org/blog/swift-6.2-released/"],
            ["title": "What's new in Swift", "detail": "WWDC session", "url": "https://developer.apple.com/videos/"]]]) {
            withAnimation(Theme.spring) { set { $0.cards.append(card) } }
        }
        await pause(1200)
        row("Card springs in", meter.stop())
        // SHUACREW_FRAMES_CARDS=<n>: the card leaves and returns n more times, long enough to profile with `sample`.
        if let n = Int(ProcessInfo.processInfo.environment["SHUACREW_FRAMES_CARDS"] ?? ""), n > 0, let card = m.turns.last?.cards.last {
            meter.start()
            for _ in 0..<n {
                withAnimation(Theme.spring) { set { $0.cards.removeAll() } }
                await pause(700)
                withAnimation(Theme.spring) { set { $0.cards.append(card) } }
                await pause(900)
            }
            row("Card out and in ×\(n)", meter.stop())
        }
        meter.start()
        set { $0.done = true }
        await pause(1500)
        withAnimation(Theme.spring) { m.mode = .rest }
        await pause(1200)
        row("Settle and close", meter.stop())
        // Nothing moving: what it costs for a finished answer to sit open, and for the notch to sit at rest.
        withAnimation(Theme.spring) { m.mode = .open }
        await pause(1500)
        meter.start()
        await pause(4000)
        row("Finished answer, sitting open", meter.stop())
        withAnimation(Theme.spring) { m.mode = .rest }
        await pause(1500)
        meter.start()
        await pause(4000)
        row("At rest", meter.stop())
        // Settings open on Home with the notch at rest: what it costs just to have the window up.
        _ = SettingsWindow.shared.snapshotWindow(.home)
        await pause(1500)
        // Something in the window animating (the music bars, a blink) means a layout pass every frame; stand in for it.
        meter.start()
        for _ in 0..<180 { NSApp.windows.first { $0.title == "ShuaCrew" }?.contentView?.needsLayout = true; await pause(16) }
        row("Settings open, animating", meter.stop())
        SettingsWindow.shared.hide()
        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        m.turns = []
        Log.line("frame report written to \(path)")
    }
}
