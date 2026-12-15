import AppKit
import QuartzCore

/// Ghost hands: Shua's own cursor. When Shua clicks, scrolls or types for you, its pointer (with a "Shua" name tag,
/// like a teammate's cursor) curves over to the spot first, so you see where it's about to act, presses with a ripple,
/// and stays with you while it works. Moving the mouse or pressing a key yourself while Shua is at work takes
/// control back at once: Shua stops, and its hands are refused until it asks you again.
@MainActor
final class GhostHands {
    static let shared = GhostHands()
    /// Where on the screen the ring is heading, -1 (left) to 1 (right): Shua's eyes follow it.
    var onGlide: (CGFloat) -> Void = { _ in }
    static let key = "shua.ghostHands"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    /// Your pointer stays where you left it: after Shua clicks somewhere, the real pointer goes straight back.
    static let keepKey = "shua.keepPointer"
    static var keepPointer: Bool { UserDefaults.standard.object(forKey: keepKey) as? Bool ?? true }
    /// How fast the hand travels (Settings → Shua → Hands): fast by default, slow to follow along.
    static let speedKey = "shua.handSpeed"
    static var speed: Double {
        switch UserDefaults.standard.string(forKey: speedKey) ?? "fast" { case "slow": 1.8; case "normal": 1; default: 0.55 }
    }
    /// The name tag: dark glass, so the cursor never reads as yours.
    private static let tagColour = NSColor(white: 0.08, alpha: 0.82).cgColor

    /// You took over: called once, so the notch can stop Shua and say so.
    var onTakeover: (() -> Void)?
    /// Shua is about to use its hands: the notch gets off the screen and lets go of the keyboard.
    var onHands: (() -> Void)?
    /// Shua's hands are mid-action (its own synthetic events must not count as you).
    private(set) var acting = false
    private var actedAt = Date.distantPast
    private var lastPoint: CGPoint?
    /// Until when hand actions are refused after you took over.
    private(set) var stoppedUntil = Date.distantPast
    private var monitors: [Any] = []
    private var panel: NSPanel?
    private let ring = CAShapeLayer(), core = CAShapeLayer(), ripple = CAShapeLayer()
    private let label = CATextLayer(), tag = CALayer()
    /// The path Shua's hand just travelled, drawn as a fading streak, plus a dot where each of its last few actions landed.
    private let trail = CAShapeLayer()
    /// Corner brackets round the control being clicked.
    private let brackets = CAShapeLayer()
    private var crumbs: [CAShapeLayer] = []
    /// "Shows its work": which step of the task this is. The brain says the total when it plans (progress tool);
    /// otherwise each hand action counts up.
    private(set) var step = 0
    private(set) var total: Int?

    /// A new question: the count starts again.
    func beginTask() { step = 0; total = nil }
    /// The brain told us where it is in its plan.
    func progress(step: Int, total: Int?) { self.step = max(0, step - 1); if let total, total > 0 { self.total = total } }
    private var hideWork: DispatchWorkItem?
    private static let size: CGFloat = 34

    var refusing: Bool { Date() < stoppedUntil }

    // MARK: acting

    /// Show the ring gliding to `p` (Quartz coordinates: top-left of the main display), wait for it to land, then
    /// run `body` (the real click/scroll/typing) while your own input is ignored.
    func act<T>(at p: CGPoint?, _ what: String, target: CGRect? = nil, _ body: () async -> T) async -> T {
        await clearTheWay()
        startWatching()
        if let p { Driving.shared.follow(p) }
        if let p, Self.enabled { await glide(to: p, label: what) }
        if let target, Self.enabled { await lock(on: target) }
        acting = true
        let home = Self.keepPointer && ProcessInfo.processInfo.environment["SHUACREW_CLICK_DRY"] == nil ? CGEvent(source: nil)?.location : nil
        let result = await body()
        // Let the app swallow the events we posted before your input counts again.
        try? await Task.sleep(for: .milliseconds(150))
        // Shua's click had to travel through the real pointer: put yours back where you left it.
        if let home, let now = CGEvent(source: nil)?.location, hypot(now.x - home.x, now.y - home.y) > 2 {
            CGWarpMouseCursorPosition(home)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        acting = false
        actedAt = Date()
        lastPoint = NSEvent.mouseLocation
        if p != nil, Self.enabled { rippleOut() }
        scheduleHide()
        return result
    }

    /// "Show me": glide to the spot and stay there a few seconds with a label, without clicking.
    func point(at p: CGPoint, _ what: String) async {
        await clearTheWay()
        await glide(to: p, label: what)
        rippleOut()
        scheduleHide(after: 5)
    }

    /// Snapshots only: the cursor on a made-up control in the middle of the screen. Nothing is clicked.
    func demo() async -> Int {
        guard let screen = NSScreen.main else { return 0 }
        let spot = CGPoint(x: screen.frame.midX, y: screen.frame.height * 0.55)
        await glide(to: CGPoint(x: spot.x - 260, y: spot.y + 120), label: "")
        await glide(to: spot, label: "Clicking Save")
        await lock(on: CGRect(x: spot.x - 44, y: spot.y - 15, width: 88, height: 30))
        scheduleHide(after: 4)
        return panel?.windowNumber ?? 0
    }

    /// Run before anything Shua clicks or types: a moment for the window server to move the keyboard back.
    func clearTheWay() async {
        onHands?()
        try? await Task.sleep(for: .milliseconds(120))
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
        // Shua's own posted clicks and moves arrive here too: only a real person's input counts.
        if let cg = e.cgEvent, cg.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return }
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
        takeOver("input \(e.type.rawValue)")
    }

    /// You're in control again: the HUD's Stop, Esc Esc, or your own mouse or keys. Shua's hands are refused for a
    /// few seconds and the turn stops.
    func takeOver(_ why: String) {
        stoppedUntil = Date().addingTimeInterval(4)
        actedAt = .distantPast
        stopWatching()
        flashStop()
        Log.line("ghost hands: you took over (\(why))")
        onTakeover?()
    }

    // MARK: accuracy

    /// Lock on: corner brackets close in around the control Shua is about to click, so you see exactly what it means.
    private func lock(on quartz: CGRect) async {
        guard let p = panel, let screen = p.screen, let root = p.contentView?.layer else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let r = CGRect(x: quartz.minX - screen.frame.minX, y: primaryHeight - quartz.maxY - screen.frame.minY, width: quartz.width, height: quartz.height).insetBy(dx: -4, dy: -4)
        let corner = min(9, r.height / 2, r.width / 2)
        let path = CGPath(roundedRect: r, cornerWidth: corner, cornerHeight: corner, transform: nil)
        if brackets.superlayer == nil { root.insertSublayer(brackets, below: ring) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        brackets.frame = root.bounds
        brackets.path = path
        brackets.fillColor = NSColor.white.withAlphaComponent(0.14).cgColor
        brackets.strokeColor = NSColor.white.withAlphaComponent(0.8).cgColor
        brackets.lineWidth = 1.2; brackets.lineJoin = .round
        brackets.shadowColor = NSColor(Theme.accent).cgColor; brackets.shadowRadius = 8; brackets.shadowOpacity = 0.9; brackets.shadowOffset = .zero
        brackets.opacity = 1
        CATransaction.commit()
        // They close in from a little outside the control.
        var t = CGAffineTransform(translationX: r.midX, y: r.midY).scaledBy(x: 1.18, y: 1.18).translatedBy(x: -r.midX, y: -r.midY)
        let close = CABasicAnimation(keyPath: "path"); close.fromValue = path.copy(using: &t); close.toValue = path; close.duration = 0.16
        close.timingFunction = CAMediaTimingFunction(name: .easeOut)
        let appear = CABasicAnimation(keyPath: "opacity"); appear.fromValue = 0; appear.toValue = 1; appear.duration = 0.1
        brackets.add(close, forKey: "close"); brackets.add(appear, forKey: "appear")
        try? await Task.sleep(for: .milliseconds(170))
    }

    /// After the click: green with a tick when the screen showed it took, amber with a question mark when it didn't.
    func settle(confirmed: Bool, _ text: String) {
        guard Self.enabled, panel != nil else { return }
        let colour = (confirmed ? NSColor.systemGreen : NSColor.systemOrange).cgColor
        let words = ((confirmed ? "✓ " : "? ") + text) as NSString
        let width = min(words.size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold)]).width + 18, 340)
        CATransaction.begin(); CATransaction.setAnimationDuration(0.18)
        label.string = words
        label.bounds = CGRect(x: 0, y: 0, width: width, height: 19)
        label.position = CGPoint(x: ring.position.x + 18 + width / 2, y: ring.position.y - 24)
        label.backgroundColor = colour
        brackets.strokeColor = colour; brackets.shadowColor = colour; brackets.fillColor = colour.copy(alpha: 0.16)
        CATransaction.commit()
        let out = CABasicAnimation(keyPath: "opacity"); out.fromValue = 1; out.toValue = 0; out.beginTime = CACurrentMediaTime() + 0.9; out.duration = 0.4
        out.fillMode = .forwards; out.isRemovedOnCompletion = false
        brackets.add(out, forKey: "out")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self else { return }
            self.label.backgroundColor = Self.tagColour
            self.brackets.removeAllAnimations(); self.brackets.opacity = 0
        }
        scheduleHide(after: confirmed ? 1.6 : 2.6)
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
        // Never in Shua's own screenshots (a snapshot run photographs the cursor itself, so there it can be read).
        p.sharingType = ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil ? .none : .readOnly
        let root = CALayer()
        p.contentView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        p.contentView?.wantsLayer = true
        p.contentView?.layer = root
        let accent = NSColor(Theme.accent)
        let s = Self.size
        // The pointer: a small pane of frosted glass, round like the iPad's, with Shua's colour glowing under it.
        // Nothing like your arrow, so the two are never confused; its centre is exactly on the spot.
        let dot = CGPath(ellipseIn: CGRect(x: 2, y: 2, width: 20, height: 20), transform: nil)
        for l in [ring, core] { l.bounds = CGRect(x: 0, y: 0, width: 24, height: 24); l.anchorPoint = CGPoint(x: 0.5, y: 0.5); l.path = dot }
        ring.fillColor = NSColor.white.withAlphaComponent(0.30).cgColor
        ring.strokeColor = NSColor.white.withAlphaComponent(0.92).cgColor
        ring.lineWidth = 1.3
        ring.shadowColor = NSColor.black.cgColor; ring.shadowRadius = 4; ring.shadowOpacity = 0.4; ring.shadowOffset = CGSize(width: 0, height: -1.5)
        core.fillColor = accent.withAlphaComponent(0.5).cgColor
        core.strokeColor = nil
        core.shadowColor = accent.cgColor; core.shadowRadius = 11; core.shadowOpacity = 1; core.shadowOffset = .zero
        ripple.bounds = CGRect(x: 0, y: 0, width: s, height: s)
        ripple.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: s, height: s), transform: nil)
        ripple.fillColor = accent.withAlphaComponent(0.15).cgColor; ripple.strokeColor = accent.cgColor; ripple.lineWidth = 2; ripple.opacity = 0
        // The name tag: "Shua · what it's doing", a pill in Shua's colour just below-right of the tip.
        label.fontSize = 11.5
        label.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        label.foregroundColor = NSColor.white.cgColor
        label.backgroundColor = Self.tagColour
        label.cornerRadius = 9.5
        label.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        label.borderWidth = 0.6
        label.alignmentMode = .center
        label.contentsScale = screen.backingScaleFactor
        label.shadowColor = NSColor.black.cgColor; label.shadowRadius = 6; label.shadowOpacity = 0.35; label.shadowOffset = CGSize(width: 0, height: -2)
        label.masksToBounds = false
        trail.fillColor = nil
        trail.strokeColor = NSColor.white.withAlphaComponent(0.4).cgColor
        trail.lineWidth = 2
        trail.lineCap = .round
        trail.shadowColor = accent.cgColor; trail.shadowRadius = 6; trail.shadowOpacity = 0.8; trail.shadowOffset = .zero
        root.addSublayer(trail)
        [ripple, core, ring, label].forEach { root.addSublayer($0); $0.opacity = 0 }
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
        onGlide(local.x / max(screen.frame.width, 1) * 2 - 1)
        let from = ring.opacity == 0 ? CGPoint(x: NSEvent.mouseLocation.x - screen.frame.minX, y: NSEvent.mouseLocation.y - screen.frame.minY) : ring.position
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [ring, core, ripple] { l.position = from; l.opacity = 1 }
        ripple.opacity = 0
        CATransaction.commit()
        let distance = hypot(local.x - from.x, local.y - from.y)
        let duration = min(0.42, max(0.16, Double(distance) / 2600)) * Self.speed
        step += 1
        if let t = total, step > t { total = step }
        let count = total.map { "\(step) of \($0)" } ?? (step > 1 ? "Step \(step)" : "")
        let words = (["Shua", count, text].filter { !$0.isEmpty }.joined(separator: " · ")) as NSString
        let width = min(words.size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .semibold)]).width + 18, 320)
        let tagOffset = CGPoint(x: 18 + width / 2, y: -24)
        // A gentle arc, the way a hand moves, rather than a ruler-straight line.
        let bend = min(distance * 0.18, 80)
        let mid = CGPoint(x: (from.x + local.x) / 2 - (local.y - from.y) / max(distance, 1) * bend,
                          y: (from.y + local.y) / 2 + (local.x - from.x) / max(distance, 1) * bend)
        func arc(_ offset: CGPoint) -> CGPath {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: from.x + offset.x, y: from.y + offset.y))
            path.addQuadCurve(to: CGPoint(x: local.x + offset.x, y: local.y + offset.y), control: CGPoint(x: mid.x + offset.x, y: mid.y + offset.y))
            return path
        }
        let timing = CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.25, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [ring, core, ripple] { l.position = local }
        label.string = words
        label.bounds = CGRect(x: 0, y: 0, width: width, height: 19)
        label.position = CGPoint(x: local.x + tagOffset.x, y: local.y + tagOffset.y)
        label.opacity = 1
        CATransaction.commit()
        if distance > 2 { drawTrail(arc(.zero), duration: duration, landing: local) }
        if distance > 2 {
            for l in [ring, core] {
                let move = CAKeyframeAnimation(keyPath: "position"); move.path = arc(.zero); move.duration = duration; move.timingFunction = timing
                l.add(move, forKey: "glide")
            }
            let follow = CAKeyframeAnimation(keyPath: "position"); follow.path = arc(tagOffset); follow.duration = duration * 1.12; follow.timingFunction = timing
            label.add(follow, forKey: "glide")
        }
        try? await Task.sleep(for: .milliseconds(Int(duration * 1000) + 60))
    }

    /// The streak: drawn along the arc as the hand moves, then it fades from the tail. The landing leaves a dot that
    /// fades over a few seconds, so the last few actions read as a short trail.
    private func drawTrail(_ path: CGPath, duration: Double, landing: CGPoint) {
        guard let root = trail.superlayer else { return }
        trail.removeAllAnimations()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        trail.path = path; trail.opacity = 1; trail.strokeStart = 0; trail.strokeEnd = 1
        CATransaction.commit()
        let draw = CABasicAnimation(keyPath: "strokeEnd"); draw.fromValue = 0; draw.toValue = 1; draw.duration = duration
        draw.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.25, 1)
        let erase = CABasicAnimation(keyPath: "strokeStart"); erase.fromValue = 0; erase.toValue = 1
        erase.beginTime = duration * 0.6; erase.duration = duration + 0.35; erase.fillMode = .forwards
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0
        fade.beginTime = duration * 0.6; fade.duration = duration + 0.35; fade.fillMode = .forwards
        let group = CAAnimationGroup(); group.animations = [draw, erase, fade]; group.duration = duration * 1.6 + 0.35
        group.fillMode = .forwards; group.isRemovedOnCompletion = false
        trail.add(group, forKey: "trail")
        // The landing dot; only the last four stay.
        let dot = CAShapeLayer()
        dot.path = CGPath(ellipseIn: CGRect(x: -2.5, y: -2.5, width: 5, height: 5), transform: nil)
        dot.position = landing
        dot.fillColor = NSColor.white.withAlphaComponent(0.85).cgColor
        dot.shadowColor = NSColor(Theme.accent).cgColor; dot.shadowRadius = 5; dot.shadowOpacity = 0.9; dot.shadowOffset = .zero
        root.insertSublayer(dot, below: ring)
        crumbs.append(dot)
        let dim = CABasicAnimation(keyPath: "opacity"); dim.fromValue = 0.9; dim.toValue = 0; dim.duration = 6
        dim.fillMode = .forwards; dim.isRemovedOnCompletion = false
        dot.add(dim, forKey: "dim")
        if crumbs.count > 4 { crumbs.removeFirst().removeFromSuperlayer() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.2) { [weak self, weak dot] in
            guard let self, let dot else { return }
            dot.removeFromSuperlayer(); self.crumbs.removeAll { $0 === dot }
        }
    }

    /// The press: the arrow dips, then the ripple spreads from the tip.
    private func press() {
        let dip = CAKeyframeAnimation(keyPath: "transform.scale")
        dip.values = [1, 0.68, 1.1, 1]; dip.keyTimes = [0, 0.3, 0.7, 1]; dip.duration = 0.28
        ring.add(dip, forKey: "press"); core.add(dip, forKey: "press")
    }

    private func rippleOut() {
        press()
        let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 1; grow.toValue = 2.2
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0.9; fade.toValue = 0
        let group = CAAnimationGroup(); group.animations = [grow, fade]; group.duration = 0.45
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ripple.add(group, forKey: "ripple")
    }

    private func flashStop() {
        label.string = "You're in control"
        label.backgroundColor = NSColor.systemGreen.cgColor
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in self?.label.backgroundColor = Self.tagColour }
        let width: CGFloat = 130
        label.bounds = CGRect(x: 0, y: 0, width: width, height: 20)
        label.opacity = 1
        scheduleHide(after: 1.4)
    }

    private func scheduleHide(after seconds: Double = 3.5) {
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
