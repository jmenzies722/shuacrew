import AppKit
import SwiftUI

/// Shua's companion while it works (owner, 2026-12-16: "make it a better experience", after Freefall's companion).
/// It flies out of the home orb to the spot Shua is working on, sits just below and beside it (never on it), and says
/// what it's doing in a glass pill with a status dot and a quiet Stop. Seven states, each readable at a glance:
/// working (a comet on the rim), thinking (the words shimmer), listening (rings that follow your voice), waiting for
/// your yes (amber, with Cancel and Allow right there, next to the button it would press), failed (one shake and a
/// plain sentence), done (a green tick, "checked" when Shua looked at the result), stopped. When the job ends it flies
/// home and fades. Never in Shua's own pictures (`sharingType = .none`). `shua.orb` (on): off brings back the bottom bar.
@MainActor
final class ShuaOrb {
    static let key = "shua.orb"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    let model = OrbModel()
    var onStop: (() -> Void)?
    /// Cancel / Allow on the pill while a step waits for the owner's yes.
    var onAnswer: ((Bool) -> Void)?
    private var panel: NSPanel?
    private var hide: DispatchWorkItem?
    private var recover: DispatchWorkItem?
    /// Where the orb's centre sits relative to the panel's bottom-left (the pill grows away from it).
    static let size = NSSize(width: 440, height: 64)
    private static let orbInset: CGFloat = 32
    private static var snapshotRun: Bool { ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] != nil }

    var windowNumber: Int? { panel?.windowNumber }

    /// Appear where Shua lives: out of the home orb when it's on screen, else at the bottom middle of the screen.
    func show(on screen: NSScreen) {
        hide?.cancel()
        let p = ensurePanel(on: screen)
        if !p.isVisible {
            model.state = .thinking
            model.text = ""
            model.flipped = false
            model.verified = false
            let home = OrbHome.shared.homeCenter
            let start = home.map { NSPoint(x: $0.x - Self.orbInset, y: $0.y - Self.size.height / 2) }
                ?? NSPoint(x: screen.visibleFrame.midX - Self.orbInset, y: screen.visibleFrame.minY + 26)
            p.setFrameOrigin(start)
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.22; p.animator().alphaValue = 1 }
        }
    }

    /// Glide beside `quartz` (global, top-left origin like clicks): below it, to its right, or to its left near the
    /// right edge, kept on screen. The target point itself is never covered, so Shua's own clicks can't land on it.
    func follow(_ quartz: CGPoint) {
        guard let p = panel, p.isVisible else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let point = CGPoint(x: quartz.x, y: primaryHeight - quartz.y)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? p.screen else { return }
        let area = screen.visibleFrame
        let flip = point.x > area.midX + area.width * 0.2
        let gap: CGFloat = 26
        // The orb's centre: down and out from the target by `gap`.
        var orb = CGPoint(x: point.x + (flip ? -gap - 8 : gap + 8), y: point.y - gap - 10)
        if orb.y - Self.size.height / 2 < area.minY + 8 { orb.y = point.y + gap + 10 } // no room below: go above
        var origin = NSPoint(x: flip ? orb.x - (Self.size.width - Self.orbInset) : orb.x - Self.orbInset, y: orb.y - Self.size.height / 2)
        origin.x = min(max(origin.x, area.minX + 4), area.maxX - Self.size.width - 4)
        origin.y = min(max(origin.y, area.minY + 4), area.maxY - Self.size.height - 4)
        // The pill never sits over the target: if clamping pushed it there, move the whole thing below or above.
        if NSRect(origin: origin, size: Self.size).insetBy(dx: -6, dy: -6).contains(point) {
            origin.y = point.y - Self.size.height - gap
            if origin.y < area.minY + 4 { origin.y = point.y + gap }
        }
        if model.flipped != flip { withAnimation(Theme.spring) { model.flipped = flip } }
        fly(p, to: origin)
    }

    private func fly(_ p: NSPanel, to origin: NSPoint, duration: Double = 0.34) {
        let from = p.frame.origin
        let distance = hypot(origin.x - from.x, origin.y - from.y)
        // A trail while it travels any real distance: the comet stretches behind it, then settles.
        if distance > 60 { model.flying = true }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            p.animator().setFrameOrigin(origin)
        }, completionHandler: { [weak self] in Task { @MainActor in self?.model.flying = false } })
    }

    func update(_ text: String, step: Int, total: Int?) {
        recover?.cancel()
        withAnimation(Theme.spring) { model.state = .acting }
        model.text = text; model.step = step; model.total = total
    }

    /// Between steps: the model is reading the result and deciding what's next.
    func thinking() {
        guard model.state == .acting else { return }
        withAnimation(Theme.spring) { model.state = .thinking }
    }

    func listening(_ on: Bool) {
        withAnimation(Theme.spring) {
            if on { model.state = .listening } else if model.state == .listening { model.state = .thinking }
        }
    }

    /// A step is waiting for the owner's yes: say what, with Cancel and Allow on the pill.
    func waiting(_ reason: String?) {
        withAnimation(Theme.spring) {
            if let reason { model.state = .review; model.note = reason } else if model.state == .review { model.state = .thinking; model.note = "" }
        }
    }

    /// A step didn't work: one shake and a plain sentence, then back to thinking (the model decides what's next).
    func failed(_ message: String) {
        withAnimation(Theme.spring) { model.state = .failed; model.note = message }
        model.shakes += 1
        recover?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.model.state == .failed else { return }
            withAnimation(Theme.spring) { self.model.state = .thinking }
        }
        recover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: work)
    }

    /// Shua looked at the end state and it's right: the done tick says "checked".
    func verified() { model.verified = true }

    /// The job ended: a tick (or a stop sign) with a word, then the orb flies home and fades.
    func finish(stopped: Bool) {
        guard let p = panel, p.isVisible else { return }
        recover?.cancel()
        withAnimation(Theme.spring) { model.state = stopped ? .stopped : .done }
        hide?.cancel()
        let work = DispatchWorkItem { [weak self, weak p] in
            guard let self, let p else { return }
            if let home = OrbHome.shared.homeCenter { self.fly(p, to: NSPoint(x: home.x - Self.orbInset, y: home.y - Self.size.height / 2), duration: 0.42) }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.42; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    private func ensurePanel(on screen: NSScreen) -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) - 1)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.sharingType = Self.snapshotRun ? .readOnly : .none
        let host = NSHostingView(rootView: OrbView(model: model, stop: { [weak self] in self?.onStop?() },
                                                   answer: { [weak self] ok in self?.onAnswer?(ok) }))
        host.frame = NSRect(origin: .zero, size: Self.size)
        p.contentView = host
        panel = p
        return p
    }
}

@MainActor
final class OrbModel: ObservableObject {
    enum State: Equatable { case acting, thinking, listening, review, failed, done, stopped, idle }
    @Published var state: State = .acting
    @Published var text = ""
    @Published var note = ""
    @Published var step = 1
    @Published var total: Int?
    /// Near the right edge the pill opens to the left of the orb.
    @Published var flipped = false
    /// Travelling between spots: the comet trail shows.
    @Published var flying = false
    /// Bumped on each failure: the orb shakes once.
    @Published var shakes = 0
    /// The end-of-job check passed.
    @Published var verified = false

    static let amber = Color(red: 1, green: 0.7, blue: 0.22)
    static let green = Color(red: 0.32, green: 0.86, blue: 0.52)
    static let red = Color(red: 0.96, green: 0.34, blue: 0.38)

    /// The status dot and the orb's colour for each state.
    func tint(_ state: State) -> Color {
        switch state {
        case .review: Self.amber
        case .failed, .stopped: Self.red
        case .done: Self.green
        case .listening: Color(red: 0.35, green: 0.62, blue: 1.0)
        default: Theme.accent
        }
    }
}

struct OrbView: View {
    @ObservedObject var model: OrbModel
    var stop: () -> Void
    var answer: (Bool) -> Void

    @Namespace private var glassSpace

    var body: some View {
        Group {
            if #available(macOS 26, *), GlassSurface<Capsule>.liquid {
                // One glass container: the pill is poured out of the orb and drawn back into it (shared glass IDs).
                // Spacing under the row's gap: orb and pill stay two drops at rest and only flow together while moving.
                GlassEffectContainer(spacing: 6) { row }
            } else { row }
        }
        .padding(.horizontal, 14)
        .frame(width: ShuaOrb.size.width, height: ShuaOrb.size.height)
        .environment(\.layoutDirection, .leftToRight)
        .animation(Theme.spring, value: model.state)
        .animation(Theme.spring, value: model.flipped)
    }

    private var row: some View {
        HStack(spacing: 10) {
            if model.flipped { Spacer(minLength: 0); pill; sphere } else { sphere; pill; Spacer(minLength: 0) }
        }
    }

    private var tint: Color { model.tint(model.state) }

    private var sphere: some View {
        ZStack {
            if model.flying { Trail(tint: tint, leftward: !model.flipped).allowsHitTesting(false) }
            OrbSphere(state: model.state, tint: tint, glassID: "orb", space: glassSpace)
                .frame(width: 36, height: 36)
        }
        .frame(width: 36, height: 36)
        .modifier(Shake(amount: CGFloat(model.shakes)))
        .animation(.linear(duration: 0.42), value: model.shakes)
        .contentShape(Circle())
        .onTapGesture { Feedback.tap(); stop() }
        .help("Stop (or move the mouse, press any key, or Esc twice)")
    }

    @ViewBuilder private var pill: some View {
        if model.state != .idle {
            HStack(spacing: 8) {
                StatusDot(color: tint, live: [.acting, .thinking, .listening].contains(model.state))
                if model.state == .acting, let total = model.total, total > 1 {
                    Text("\(min(model.step, total))/\(total)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                }
                Group {
                    if model.state == .thinking { OrbShimmer(text: line) } else {
                        Text(line).foregroundStyle(.white.opacity(0.95))
                    }
                }
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1).truncationMode(.tail)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.15), value: line)
                trailing
            }
            .padding(.leading, 12).padding(.trailing, model.state == .review ? 4 : 5)
            .frame(height: 34)
            .frame(maxWidth: 360, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .modifier(PillGlass(tone: model.state == .review ? OrbModel.amber : model.state == .failed ? OrbModel.red : nil, space: glassSpace))
        }
    }

    /// The pill's end: Cancel and Allow while a step waits for a yes, nothing once it's over, else a quiet Stop.
    @ViewBuilder private var trailing: some View {
        switch model.state {
        case .review:
            HStack(spacing: 4) {
                Button { Feedback.tap(); answer(false) } label: {
                    Text("Cancel").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
                Button { Feedback.tap(); answer(true) } label: {
                    Text("Allow").font(.system(size: 12, weight: .bold)).foregroundStyle(.black.opacity(0.85))
                        .padding(.horizontal, 12).frame(height: 26)
                        .background(Capsule().fill(OrbModel.amber))
                }
                .buttonStyle(.plain)
                .help("Go ahead (Touch ID if you asked for it)")
            }
        case .done, .stopped:
            EmptyView()
        default:
            Button(action: { Feedback.tap(); stop() }) {
                RoundedRectangle(cornerRadius: 1.5).fill(.white.opacity(0.9))
                    .frame(width: 7.5, height: 7.5)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(.white.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .help("Stop")
        }
    }

    private var line: String {
        switch model.state {
        case .listening: "Listening…"
        case .thinking: model.text.isEmpty ? "Thinking…" : "Thinking about what's next…"
        case .review: model.note.isEmpty ? (OrbHome.enabled ? "Waiting for your yes in the chat" : "Waiting for your yes in the notch") : "\(model.note.prefix(1).uppercased())\(model.note.dropFirst())?"
        case .failed: model.note.isEmpty ? "That didn't work" : model.note
        case .done: model.verified ? "Done · checked" : "Done"
        case .stopped: "Stopped"
        default: model.text.isEmpty ? "Working…" : model.text
        }
    }
}

/// The dot at the start of the pill: the state's colour, breathing while Shua is busy.
private struct StatusDot: View {
    var color: Color
    var live: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !live)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let glow = live ? 0.5 + 0.5 * sin(t * 4) : 1
            Circle().fill(color)
                .frame(width: 7, height: 7)
                .shadow(color: color.opacity(0.4 + 0.5 * glow), radius: 4)
        }
        .frame(width: 8, height: 8)
    }
}

/// Words with a light passing over them: Shua is thinking, not stuck.
private struct OrbShimmer: View {
    var text: String
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let phase = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
            Text(text)
                .foregroundStyle(.white.opacity(0.55))
                .overlay(
                    Text(text).foregroundStyle(.white)
                        .mask(LinearGradient(stops: [.init(color: .clear, location: phase - 0.25), .init(color: .white, location: phase),
                                                     .init(color: .clear, location: phase + 0.25)],
                                             startPoint: .leading, endPoint: .trailing))
                )
        }
    }
}

/// A short comet behind the orb while it flies to the next spot.
private struct Trail: View {
    var tint: Color
    var leftward: Bool
    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: [tint.opacity(0), tint.opacity(0.55)], startPoint: leftward ? .leading : .trailing, endPoint: leftward ? .trailing : .leading))
            .frame(width: 64, height: 10)
            .blur(radius: 3)
            .offset(x: leftward ? -30 : 30)
            .transition(.opacity)
    }
}

/// One quick shake (each bump of `amount` is one shake).
private struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 5 * sin(amount * .pi * 4), y: 0))
    }
}

/// The pill's glass: real Liquid Glass sharing the orb's container, or the dark capsule before macOS 26.
private struct PillGlass: ViewModifier {
    /// Amber while waiting for a yes, red after a failure, else plain dark glass.
    var tone: Color?
    var space: Namespace.ID
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), GlassSurface<Capsule>.liquid {
            content
                // Dark enough that white text reads over any app behind it, still glass at the rim.
                .glassEffect(.regular.tint(tone.map { $0.opacity(0.3) } ?? Color.black.opacity(0.62)).interactive(), in: Capsule())
                // A dark floor under the glass, so the pill reads the same over any window (without it the colours of
                // whatever sat behind came through in blocks).
                .background(Capsule().fill(Color.black.opacity(tone == nil ? 0.42 : 0.5)))
                .glassEffectID("pill", in: space)
                .glassEffectTransition(.matchedGeometry)
        } else {
            content
                .background(Capsule().fill(Color(white: 0.06).opacity(0.92)))
                .overlay(Capsule().stroke(tone?.opacity(0.55) ?? .white.opacity(0.13), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
        }
    }
}

/// The orb itself. Every motion is worked out from the clock (a TimelineView), not started once with a repeating
/// animation: those froze halfway whenever another animation on the orb (hover, a state change) cut in (owner,
/// 2026-12-15: "the spinning orb gets stuck halfway"). Inside the glass a soft colour swirl turns slowly at rest and
/// fast while Shua works; working, a comet circles the rim; listening, three bars move with the clock.
struct OrbSphere: View {
    var state: OrbModel.State
    var tint: Color
    var glassID: String? = nil
    var space: Namespace.ID? = nil

    private static let cyan = Color(red: 0.36, green: 0.86, blue: 1.0)
    private static let pink = Color(red: 0.96, green: 0.46, blue: 0.86)

    var body: some View {
        let busy = state == .acting || state == .listening || state == .thinking
        // At rest SwiftUI's clock stops and the swirl turns in Core Animation (`RestingSwirl`), which runs outside the app:
        // the home orb is always on screen, and redrawing it from a clock cost ~15% of a core all day (10 a second
        // cost the same as 24; measured with top: ~20% → ~6%, wakeups 25 → 2 a second).
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !busy)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let breathe = 0.5 + 0.5 * sin(t * (busy ? 4.0 : 1.2))
            ZStack {
                // Halo: brighter and quicker while working.
                Circle().fill(tint).blur(radius: busy ? 11 : 9).opacity((busy ? 0.32 : 0.18) + (busy ? 0.3 : 0.16) * breathe)
                ball(t: t, busy: busy)
            }
        }
        .contentTransition(.symbolEffect(.replace))
    }

    @ViewBuilder private func mark(t: Double) -> some View {
        switch state {
        case .thinking:
            // Shua's eyes, looking side to side: reading what happened, deciding what's next.
            HStack(spacing: 5) {
                ForEach(0..<2, id: \.self) { _ in Capsule().fill(.white).frame(width: 3.2, height: 6.5) }
            }
            .offset(x: 2.2 * sin(t * 2.2))
        case .failed:
            Image(systemName: "exclamationmark").font(.system(size: 13, weight: .heavy)).foregroundStyle(.white)
        case .acting:
            ZStack {
                Circle().stroke(.white.opacity(0.1), lineWidth: 1.6)
                Circle().trim(from: 0, to: 0.34)
                    .stroke(AngularGradient(colors: [.white.opacity(0), .white.opacity(0.95)], center: .center,
                                            startAngle: .degrees(0), endAngle: .degrees(0.34 * 360)),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.radians(t.truncatingRemainder(dividingBy: 1.1) / 1.1 * 2 * .pi))
            }
            .padding(-4)
        case .listening:
            ZStack {
                // Rings going out from the orb, like a voice carrying.
                ForEach(0..<2, id: \.self) { i in
                    let p = (t * 0.9 + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                    Circle().stroke(tint.opacity(0.7 * (1 - p)), lineWidth: 1.5).scaleEffect(1 + 0.7 * p)
                }
                HStack(spacing: 2.5) {
                ForEach(0..<3, id: \.self) { i in
                    let h = 6 + 8 * (0.5 + 0.5 * sin(t * 7 + Double(i) * 1.3))
                    Capsule().fill(.white).frame(width: 2.5, height: h)
                }
                }
            }
        case .review:
            Image(systemName: "hand.raised.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
        case .done:
            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).transition(.scale.combined(with: .opacity))
        case .stopped:
            Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
        case .idle:
            EmptyView()
        }
    }

    /// The colour inside: a turning swirl of the state's colour with cyan and pink, deep at the bottom, a glint on top.
    private func core(t: Double, busy: Bool) -> some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            let turn = t * (busy ? 220 : 14)
            ZStack {
                if busy {
                    Circle().fill(AngularGradient(colors: [tint, Self.cyan, tint, Self.pink, tint], center: .center))
                        .rotationEffect(.degrees(turn))
                        .blur(radius: d * 0.12)
                        .opacity(0.95)
                } else {
                    RestingSwirl(colors: [tint, Self.cyan, tint, Self.pink, tint], period: 360 / 14)
                        .blur(radius: d * 0.12)
                        .opacity(0.8)
                }
                Circle().fill(RadialGradient(colors: [.clear, .black.opacity(0.45)], center: UnitPoint(x: 0.5, y: 0.35),
                                             startRadius: d * 0.15, endRadius: d * 0.62))
                Ellipse().fill(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .frame(width: d * 0.5, height: d * 0.24).offset(y: -d * 0.24)
            }
            .frame(width: d, height: d)
            .clipShape(Circle())
        }
    }

    /// The ball: the core under Liquid Glass (macOS 26+), else the core with a lit rim.
    @ViewBuilder private func ball(t: Double, busy: Bool) -> some View {
        if #available(macOS 26, *), GlassSurface<Capsule>.liquid, let space {
            // The mark is part of the glass's own content: anything layered over a glass shape in a container (a
            // sibling or an overlay) is drawn under the glass and vanished (the tick, the eyes and the "!").
            ZStack { core(t: t, busy: busy); mark(t: t) }
                .glassEffect(.regular.tint(tint.opacity(0.25)).interactive(), in: Circle())
                .glassEffectID(glassID ?? "orb", in: space)
        } else {
            ZStack { core(t: t, busy: busy); mark(t: t) }
                .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
        }
    }
}

/// The resting orb's swirl: a conic gradient turned by a Core Animation rotation, so it moves without SwiftUI redrawing
/// the orb (the window server runs it; the app's main thread does nothing between frames).
private struct RestingSwirl: NSViewRepresentable {
    var colors: [Color]
    var period: Double

    final class Swirl: NSView {
        let gradient = CAGradientLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            gradient.type = .conic
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 0.5, y: 0)
            layer?.addSublayer(gradient)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            // A square larger than the view, so its corners never show while it turns (the ball is clipped round).
            let side = max(bounds.width, bounds.height) * 1.5
            gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); spin() }
        var period: Double = 26 { didSet { if period != oldValue { spin(force: true) } } }
        func spin(force: Bool = false) {
            guard window != nil, force || gradient.animation(forKey: "spin") == nil else { return }
            let a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.fromValue = 0
            a.toValue = -2 * Double.pi   // clockwise on screen, like the SwiftUI swirl
            a.duration = period
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            gradient.add(a, forKey: "spin")
        }
    }

    func makeNSView(context: Context) -> Swirl { let v = Swirl(); update(v); return v }
    func updateNSView(_ v: Swirl, context: Context) { update(v) }
    private func update(_ v: Swirl) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        v.gradient.colors = colors.map { NSColor($0).cgColor }
        CATransaction.commit()
        v.period = period
    }
}
