import AppKit
import QuartzCore

/// Ghost hands: when Shua clicks, scrolls or types for you, a glowing ring glides to the spot first, so you see where
/// it's about to act, then ripples as it does. Moving the mouse or pressing a key yourself while Shua is at work takes
/// control back at once: Shua stops, and its hands are refused until it asks you again.
@MainActor
final class GhostHands {
    static let shared = GhostHands()
    static let key = "shua.ghostHands"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// You took over: called once, so the notch can stop Shua and say so.
    var onTakeover: (() -> Void)?
    /// Shua's hands are mid-action (its own synthetic events must not count as you).
    private(set) var acting = false
    private var actedAt = Date.distantPast
    private var lastPoint: CGPoint?
    /// Until when hand actions are refused after you took over.
    private(set) var stoppedUntil = Date.distantPast
    private var monitors: [Any] = []
    private var panel: NSPanel?
    private let ring = CAShapeLayer(), core = CAShapeLayer(), ripple = CAShapeLayer()
    private let label = CATextLayer()
    private var hideWork: DispatchWorkItem?
    private static let size: CGFloat = 34

    var refusing: Bool { Date() < stoppedUntil }

    // MARK: acting

    /// Show the ring gliding to `p` (Quartz coordinates: top-left of the main display), wait for it to land, then
    /// run `body` (the real click/scroll/typing) while your own input is ignored.
    func act<T>(at p: CGPoint?, _ what: String, _ body: () async -> T) async -> T {
        startWatching()
        if let p, Self.enabled { await glide(to: p, label: what) }
        acting = true
        let result = await body()
        // Let the app swallow the events we posted before your input counts again.
        try? await Task.sleep(for: .milliseconds(150))
        acting = false
        actedAt = Date()
        lastPoint = NSEvent.mouseLocation
        if p != nil, Self.enabled { rippleOut() }
        scheduleHide()
        return result
    }

    // MARK: take back control

    private func startWatching() {
        guard monitors.isEmpty else { return }
        let handler: (NSEvent) -> Void = { [weak self] e in Task { @MainActor in self?.input(e) } }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel], handler: handler) { monitors.append(m) }
    }

    private func stopWatching() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    private func input(_ e: NSEvent) {
        // Only while Shua is actively using its hands (the last action within 20 s), and never Shua's own events.
        guard !acting, Date().timeIntervalSince(actedAt) < 20, Date().timeIntervalSince(actedAt) > 0.25 else {
            if Date().timeIntervalSince(actedAt) >= 20 && !acting { stopWatching() }
            return
        }
        if e.type == .mouseMoved, let last = lastPoint {
            // A twitch isn't a takeover: a real move of more than ~30 points is.
            let now = NSEvent.mouseLocation
            guard hypot(now.x - last.x, now.y - last.y) > 30 else { return }
        }
        stoppedUntil = Date().addingTimeInterval(4)
        actedAt = .distantPast
        stopWatching()
        flashStop()
        Log.line("ghost hands: you took over (\(e.type.rawValue))")
        onTakeover?()
    }

    // MARK: drawing

    private func ensurePanel(for screen: NSScreen) -> NSPanel {
        if let panel, panel.screen == screen { return panel }
        panel?.orderOut(nil)
        let p = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        p.isOpaque = false
        p.backgroundColor = .clear
        p.ignoresMouseEvents = true
        p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.sharingType = .none // never in Shua's own screenshots
        let root = CALayer()
        p.contentView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        p.contentView?.wantsLayer = true
        p.contentView?.layer = root
        let accent = NSColor(Theme.accent)
        let s = Self.size
        for l in [ripple, ring, core] { l.bounds = CGRect(x: 0, y: 0, width: s, height: s); l.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: s, height: s), transform: nil) }
        ring.fillColor = accent.withAlphaComponent(0.18).cgColor
        ring.strokeColor = accent.cgColor
        ring.lineWidth = 2.5
        ring.shadowColor = accent.cgColor; ring.shadowRadius = 10; ring.shadowOpacity = 0.9; ring.shadowOffset = .zero
        core.path = CGPath(ellipseIn: CGRect(x: s / 2 - 4, y: s / 2 - 4, width: 8, height: 8), transform: nil)
        core.fillColor = NSColor.white.cgColor
        ripple.fillColor = nil; ripple.strokeColor = accent.cgColor; ripple.lineWidth = 2; ripple.opacity = 0
        label.fontSize = 12
        label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        label.foregroundColor = NSColor.white.cgColor
        label.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        label.cornerRadius = 8
        label.alignmentMode = .center
        label.contentsScale = screen.backingScaleFactor
        [ripple, ring, core, label].forEach { root.addSublayer($0); $0.opacity = 0 }
        panel = p
        return p
    }

    private func glide(to quartz: CGPoint, label text: String) async {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let global = CGPoint(x: quartz.x, y: primaryHeight - quartz.y) // AppKit coordinates
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(global) }) ?? NSScreen.main else { return }
        let p = ensurePanel(for: screen)
        p.orderFrontRegardless()
        hideWork?.cancel()
        let local = CGPoint(x: global.x - screen.frame.minX, y: global.y - screen.frame.minY)
        let from = ring.opacity == 0 ? CGPoint(x: NSEvent.mouseLocation.x - screen.frame.minX, y: NSEvent.mouseLocation.y - screen.frame.minY) : ring.position
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [ring, core, ripple] { l.position = from; l.opacity = 1 }
        ripple.opacity = 0
        CATransaction.commit()
        let distance = hypot(local.x - from.x, local.y - from.y)
        let duration = min(0.45, max(0.18, Double(distance) / 2200))
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1))
        for l in [ring, core, ripple] { l.position = local }
        let words = text as NSString
        let width = words.size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]).width + 18
        label.string = text
        label.bounds = CGRect(x: 0, y: 0, width: width, height: 20)
        label.position = CGPoint(x: local.x + Self.size / 2 + width / 2 + 6, y: local.y - Self.size / 2 - 4)
        label.opacity = text.isEmpty ? 0 : 1
        CATransaction.commit()
        try? await Task.sleep(for: .milliseconds(Int(duration * 1000) + 60))
    }

    private func rippleOut() {
        let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 1; grow.toValue = 2.2
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0.9; fade.toValue = 0
        let group = CAAnimationGroup(); group.animations = [grow, fade]; group.duration = 0.45
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ripple.add(group, forKey: "ripple")
    }

    private func flashStop() {
        label.string = "You're in control"
        let width: CGFloat = 130
        label.bounds = CGRect(x: 0, y: 0, width: width, height: 20)
        label.opacity = 1
        scheduleHide(after: 1.4)
    }

    private func scheduleHide(after seconds: Double = 2.2) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            CATransaction.begin(); CATransaction.setAnimationDuration(0.35)
            [self.ring, self.core, self.label, self.ripple].forEach { $0.opacity = 0 }
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in if self?.ring.opacity == 0 { self?.panel?.orderOut(nil) } }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
