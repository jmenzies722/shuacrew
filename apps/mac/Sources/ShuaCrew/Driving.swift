import AppKit
import QuartzCore
import SwiftUI
import ShuaCrewCore

/// Shua at the wheel. While Shua's hands are working:
/// - the screen's edge glows in Shua's colour, so it's obvious at a glance that the Mac is being driven;
/// - a small HUD at the bottom says what Shua is doing ("2 of 5 · Clicking Compose") with a Stop button;
/// - a live ScreenCaptureKit stream watches the screen, so each action waits exactly until the app has settled and
///   the picture the brain gets next is already in memory.
/// Moving your mouse, typing, or Stop hands control back at once (`GhostHands.takeOver`). Everything ends by itself
/// a few seconds after the last action.
@MainActor
final class Driving {
    static let shared = Driving()
    let live = LiveScreen()
    /// Shua's own windows, left out of the stream.
    var ownWindows: () -> [Int] = { [] }
    /// Live eyes (Settings → Shua → Hands): on by default. Off, actions wait a fixed moment and a look takes a screenshot.
    static let liveKey = "shua.liveEyes"
    static var liveEnabled: Bool { UserDefaults.standard.object(forKey: liveKey) as? Bool ?? true }
    /// The edge glow and HUD (Settings → Shua → Hands).
    static let hudKey = "shua.driveHUD"
    static var hudEnabled: Bool { UserDefaults.standard.object(forKey: hudKey) as? Bool ?? true }

    /// Talk while Shua drives (Settings → Shua → Hands): the mic stays open on this Mac while the hands work, so
    /// you can say "stop" or "no, the other one" at any moment. On by default.
    static let earsKey = "shua.driveEars"
    static var earsEnabled: Bool { UserDefaults.standard.object(forKey: earsKey) as? Bool ?? true }

    private(set) var active = false
    /// You've started talking: the hands wait between steps until it's clear what you said.
    private(set) var held = false
    private var aborted: String?
    private var heldText = ""
    private var holdLimit: DispatchWorkItem?
    private let hud = DriveHUD()
    /// The floating orb (Skydive-style) that replaces the bottom bar when `shua.orb` is on.
    let orb = ShuaOrb()
    private var hudPanel: NSPanel?
    private var edgePanel: NSPanel?
    private var idle: DispatchWorkItem?
    private static var snapshotRun: Bool { ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] != nil }

    /// Before each hand action: show that Shua is driving and start watching the screen.
    func begin(_ what: String, on screen: NSScreen) async {
        armIdle()
        hud.text = what
        hud.step = GhostHands.shared.step + 1
        hud.total = GhostHands.shared.total
        if !held { orb.update(what, step: hud.step, total: hud.total) }
        if !active {
            active = true
            OrbHome.shared.driving(true)
            hud.stopped = false
            if Self.hudEnabled { show(on: screen) }
            Log.line("driving: on")
            // Local eyes load while the first steps run (~3 s), so they're warm if a step needs them.
            Task.detached(priority: .utility) { _ = await LocalVision.shared.start() }
        }
        if Self.liveEnabled, !live.running, ScreenAccess.granted() {
            let t = Date()
            do {
                try await live.start(on: screen, excluding: ownWindows())
                Log.line("driving: live eyes on in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
            } catch { Log.line("driving: live eyes failed: \(error.localizedDescription)") }
        }
    }

    /// After an action: wait for the screen to settle. With live eyes that's measured; without, a fixed moment.
    func settle() async -> (moved: Bool, ms: Int) {
        armIdle()
        if live.running {
            let r = await live.settle()
            // The settled screen goes to the local eyes now (only if it changed), so asking about it later is quick.
            if let frame = live.frame() { Task.detached(priority: .utility) { await LocalVision.shared.offer(frame) } }
            return r
        }
        try? await Task.sleep(for: .milliseconds(350))
        return (true, 350)
    }

    /// The orb glides beside the spot Shua is about to act on (global, top-left origin).
    func follow(_ quartz: CGPoint) { if active, ShuaOrb.enabled { orb.follow(quartz) } }

    /// A step waits for the owner's yes (nil: it was answered).
    func waitingForYes(_ reason: String?) { if active { orb.waiting(reason) } }

    /// A step finished and the brain is deciding what's next: the orb's words shimmer.
    func between() { if active { orb.thinking() } }

    /// A step didn't work: the orb shakes once and says it plainly.
    func failed(_ message: String) { if active { orb.failed(message) } }

    /// Shua checked the end state and it's right: the done tick says "checked".
    func verified() { orb.verified() }

    // MARK: eyes while you talk

    private var watchEnd: DispatchWorkItem?
    private var watchUntil = Date.distantPast
    /// Eyes on from the moment you start talking (or send an ask) until shortly after the turn is over: the first look
    /// comes straight from the stream, and each step's result can carry a fresh picture when the screen changed.
    /// Memory only, Shua's own windows left out; macOS shows its recording dot while it runs.
    func watch(on screen: NSScreen, for seconds: Double = 90) async {
        guard Self.liveEnabled, ScreenAccess.granted() else { return }
        armWatch(seconds)
        guard !live.running else { return }
        let t = Date()
        do {
            try await live.start(on: screen, excluding: ownWindows())
            Log.line("eyes: live from the ask in \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        } catch { Log.line("eyes: live failed: \(error.localizedDescription)") }
    }

    /// The turn is over: keep the eyes a few seconds more (a follow-up is likely), then rest them.
    func unwatch(after seconds: Double = 8) { armWatch(seconds) }

    private func armWatch(_ seconds: Double) {
        watchEnd?.cancel()
        watchUntil = Date().addingTimeInterval(seconds)
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.active, self.live.running else { return }
            self.live.stop()
            Log.line("eyes: rested")
        }
        watchEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// The newest frame from the stream, or nil when it isn't running.
    func frame() -> CGImage? { live.running ? live.frame() : nil }

    /// You started talking while Shua drives: the hands pause before their next step. Up to 20 s, then they carry on.
    func hold() {
        guard active, !held else { return }
        held = true
        heldText = hud.text
        hud.text = "Listening…"
        orb.listening(true)
        armIdle()
        holdLimit?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.release() }
        holdLimit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
        Log.line("driving: paused, you're talking")
    }

    /// What you said wasn't for the hands (noise, Shua's own voice, a yes to a question): carry on.
    func release() {
        holdLimit?.cancel(); holdLimit = nil
        guard held else { return }
        held = false
        hud.text = heldText
        orb.listening(false)
        armIdle()
    }

    /// What you said changes or stops the job: the batch running now ends before its next step.
    func abort(_ why: String) {
        aborted = why
        release()
        Log.line("driving: batch stopped, \(why)")
    }

    /// Between steps: wait while you're talking.
    func waitIfHeld() async {
        while held { try? await Task.sleep(for: .milliseconds(80)) }
    }

    /// Why the running batch must stop, once (nil: carry on).
    func takeAbort() -> String? { defer { aborted = nil }; return aborted }
    /// Something you said is stopping the running batch.
    var aborting: Bool { aborted != nil }
    /// A new batch starts clean.
    func clearAbort() { aborted = nil }

    func end() {
        idle?.cancel(); idle = nil
        holdLimit?.cancel(); holdLimit = nil
        held = false
        guard active else { return }
        active = false
        OrbHome.shared.driving(false)
        // Eyes stay on while a turn is still watching (armWatch rests them); otherwise they stop with the hands.
        if Date() >= watchUntil { live.stop() }
        for p in [hudPanel, edgePanel].compactMap({ $0 }) {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
        }
        orb.finish(stopped: hud.stopped)
        Log.line("driving: off")
    }

    /// Stop pressed on the HUD.
    fileprivate func stopPressed() {
        hud.stopped = true
        GhostHands.shared.takeOver("Stop on the HUD")
        end()
    }

    private func armIdle() {
        idle?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.end() }
        idle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    // MARK: drawing

    private func show(on screen: NSScreen) {
        let edge = edgePanel(on: screen)
        var panels = [edge]
        if ShuaOrb.enabled {
            orb.onStop = { [weak self] in self?.stopPressed() }
            orb.show(on: screen)
        } else { panels.append(hudPanel(on: screen)) }
        for p in panels {
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.2; p.animator().alphaValue = 1 }
        }
    }

    private func basePanel(_ frame: NSRect, clickThrough: Bool) -> NSPanel {
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) - 1)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = clickThrough
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        // Never in Shua's own screenshots or the live stream: the model sees the app, not Shua's chrome.
        p.sharingType = Self.snapshotRun ? .readOnly : .none
        return p
    }

    private func edgePanel(on screen: NSScreen) -> NSPanel {
        if let edgePanel, edgePanel.screen == screen { return edgePanel }
        edgePanel?.orderOut(nil)
        let p = basePanel(screen.frame, clickThrough: true)
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        let accent = NSColor(Theme.accent)
        let ring = CALayer()
        ring.frame = view.bounds
        ring.borderWidth = 2.5
        ring.borderColor = accent.withAlphaComponent(0.9).cgColor
        ring.cornerRadius = 10
        ring.shadowColor = accent.cgColor
        ring.shadowRadius = 14
        ring.shadowOpacity = 1
        ring.shadowOffset = .zero
        // Only the border casts the glow (a path round the edge), so nothing over the screen is tinted.
        ring.shadowPath = CGPath(roundedRect: view.bounds.insetBy(dx: 1, dy: 1), cornerWidth: 10, cornerHeight: 10, transform: nil)
            .copy(strokingWithWidth: 3, lineCap: .round, lineJoin: .round, miterLimit: 1)
        view.layer?.addSublayer(ring)
        // A slow breath: opacity only, animated by the window server (no redraws).
        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 1; breathe.toValue = 0.45; breathe.duration = 1.4
        breathe.autoreverses = true; breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ring.add(breathe, forKey: "breathe")
        p.contentView = view
        edgePanel = p
        return p
    }

    private func hudPanel(on screen: NSScreen) -> NSPanel {
        let size = NSSize(width: 380, height: 46)
        let origin = NSPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 22)
        if let hudPanel, hudPanel.screen == screen { hudPanel.setFrameOrigin(origin); return hudPanel }
        hudPanel?.orderOut(nil)
        let p = basePanel(NSRect(origin: origin, size: size), clickThrough: false)
        let host = NSHostingView(rootView: DriveHUDView(model: hud, stop: { [weak self] in self?.stopPressed() }))
        host.frame = NSRect(origin: .zero, size: size)
        p.contentView = host
        hudPanel = p
        return p
    }

    /// Snapshots: the HUD and edge as they look mid-task, on the main screen. Nothing is clicked.
    func demo() async -> [Int] {
        guard let screen = NSScreen.main else { return [] }
        GhostHands.shared.progress(step: 2, total: 5)
        await begin("Clicking Compose", on: screen)
        orb.follow(CGPoint(x: screen.frame.midX - 120, y: screen.frame.height * 0.42))
        try? await Task.sleep(for: .milliseconds(450))
        return [hudPanel?.windowNumber, orb.windowNumber, edgePanel?.windowNumber].compactMap { $0 }
    }
}

/// What the HUD shows.
@MainActor
final class DriveHUD: ObservableObject {
    @Published var text = ""
    @Published var step = 1
    @Published var total: Int?
    @Published var stopped = false
}

struct DriveHUDView: View {
    @ObservedObject var model: DriveHUD
    var stop: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Circle().fill(Theme.accent).frame(width: 7, height: 7)
                .shadow(color: Theme.accent, radius: 4)
            if let total = model.total {
                Text("\(min(model.step, total))/\(total)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.5))
            }
            Text(model.text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.15), value: model.text)
            // Any key or a real mouse move takes over; esc is the one people reach for.
            Text("esc")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))
                .padding(.horizontal, 5).padding(.vertical, 1.5)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.22), lineWidth: 0.8))
                .help("Press any key or move the mouse to take over")
            Button(action: stop) {
                Text("Stop")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13).padding(.vertical, 5)
                    .background(Capsule().fill(Color(red: 0.95, green: 0.27, blue: 0.27)))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 14).padding(.trailing, 6)
        .frame(height: 36)
        .background(Capsule().fill(Color(white: 0.07).opacity(0.94)))
        .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .padding(5)
    }
}

/// Marks: Shua draws on the screen to show you something (circle a button, box a paragraph, point an arrow, put a
/// note beside it). A click-through layer over everything; never in Shua's own screenshots; fades by itself.
@MainActor
final class Marks {
    static let shared = Marks()
    private var panel: NSPanel?
    private var fade: DispatchWorkItem?

    enum Shape: String { case circle, box, arrow, underline, text }
    struct Mark {
        var shape: Shape
        /// Global, top-left origin (like clicks).
        var rect: CGRect
        var text: String?
        var color: NSColor
    }

    static func color(_ name: String?) -> NSColor {
        switch name?.lowercased() {
        case "red": .systemRed; case "green": .systemGreen; case "yellow": .systemYellow; case "orange": .systemOrange
        case "blue": .systemBlue; case "purple": .systemPurple; case "pink": .systemPink; case "white": .white
        default: NSColor(Theme.accent)
        }
    }

    func clear() {
        fade?.cancel()
        panel?.contentView?.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        panel?.orderOut(nil)
    }

    func draw(_ marks: [Mark], seconds: Double) {
        clear()
        guard let first = marks.first else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let centre = CGPoint(x: first.rect.midX, y: primaryHeight - first.rect.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(centre) }) ?? NSScreen.main else { return }
        let p = panel(on: screen)
        guard let root = p.contentView?.layer else { return }
        for m in marks {
            // Global top-left → this panel's bottom-left.
            let r = CGRect(x: m.rect.minX - screen.frame.minX, y: primaryHeight - m.rect.maxY - screen.frame.minY, width: m.rect.width, height: m.rect.height)
            for layer in layers(for: m, in: r, scale: screen.backingScaleFactor) {
                root.addSublayer(layer)
                let appear = CABasicAnimation(keyPath: "opacity"); appear.fromValue = 0; appear.toValue = 1; appear.duration = 0.18
                layer.add(appear, forKey: "in")
            }
        }
        p.orderFrontRegardless()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let p = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; p.animator().alphaValue = 0 }, completionHandler: { [weak self] in
                self?.clear(); p.alphaValue = 1
            })
        }
        fade = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1.5, min(seconds, 60)), execute: work)
    }

    private func layers(for m: Mark, in r: CGRect, scale: CGFloat) -> [CALayer] {
        var out: [CALayer] = []
        let stroke = CAShapeLayer()
        stroke.fillColor = nil
        stroke.strokeColor = m.color.cgColor
        stroke.lineWidth = 3
        stroke.lineCap = .round; stroke.lineJoin = .round
        stroke.shadowColor = m.color.cgColor; stroke.shadowRadius = 6; stroke.shadowOpacity = 0.8; stroke.shadowOffset = .zero
        switch m.shape {
        case .circle:
            // A hand-drawn feel: an ellipse a little bigger than the target.
            stroke.path = CGPath(ellipseIn: r.insetBy(dx: -max(10, r.width * 0.12), dy: -max(8, r.height * 0.25)), transform: nil)
        case .box:
            stroke.path = CGPath(roundedRect: r.insetBy(dx: -6, dy: -6), cornerWidth: 8, cornerHeight: 8, transform: nil)
        case .underline:
            let path = CGMutablePath(); path.move(to: CGPoint(x: r.minX, y: r.minY - 4)); path.addLine(to: CGPoint(x: r.maxX, y: r.minY - 4))
            stroke.path = path
        case .arrow:
            // From up-left of the target, ending just short of it.
            let tip = CGPoint(x: r.minX - 4, y: r.maxY + 4)
            let tail = CGPoint(x: tip.x - 90, y: tip.y + 70)
            let path = CGMutablePath()
            path.move(to: tail); path.addQuadCurve(to: tip, control: CGPoint(x: tail.x + 10, y: tip.y + 10))
            let angle = atan2(tip.y - (tip.y + 10), tip.x - (tail.x + 10))
            for side in [-1.0, 1.0] {
                path.move(to: tip)
                path.addLine(to: CGPoint(x: tip.x - 14 * cos(angle + side * 0.5), y: tip.y - 14 * sin(angle + side * 0.5)))
            }
            stroke.path = path
        case .text:
            break
        }
        if m.shape != .text { out.append(stroke) }
        if let text = m.text, !text.isEmpty {
            let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            let width = min((text as NSString).size(withAttributes: [.font: font]).width + 20, 360)
            let label = CATextLayer()
            label.string = text
            label.font = font; label.fontSize = 13
            label.foregroundColor = NSColor.white.cgColor
            label.backgroundColor = m.color.withAlphaComponent(0.92).cgColor
            label.cornerRadius = 11
            label.alignmentMode = .center
            label.truncationMode = .end
            label.contentsScale = scale
            label.bounds = CGRect(x: 0, y: 0, width: width, height: 22)
            // Beside the mark: under it, or above when it's near the bottom.
            let below = r.minY - 22 > 40
            label.position = CGPoint(x: max(width / 2 + 8, r.midX), y: below ? r.minY - (m.shape == .circle ? 26 : 20) : r.maxY + 20)
            label.shadowColor = NSColor.black.cgColor; label.shadowRadius = 6; label.shadowOpacity = 0.35; label.shadowOffset = CGSize(width: 0, height: -2)
            out.append(label)
        }
        return out
    }

    private func panel(on screen: NSScreen) -> NSPanel {
        if let panel, panel.screen == screen { return panel }
        panel?.orderOut(nil)
        let p = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) - 1)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.sharingType = ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil ? .none : .readOnly
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        p.contentView = view
        panel = p
        return p
    }
}
