import AppKit
import SwiftUI

/// Shua's orb: while Shua drives, a small glowing sphere floats beside the spot it's working on, with what it's doing
/// in a glass pill and a Stop button. It follows each click (it sits just below and beside the target, never on it),
/// listens when you talk (wave), turns amber while a step waits for your yes, and lands with a tick when the job ends.
/// Never in Shua's own pictures (`sharingType = .none`). `shua.orb` (on): off brings back the bottom Stop bar.
@MainActor
final class ShuaOrb {
    static let key = "shua.orb"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    let model = OrbModel()
    var onStop: (() -> Void)?
    private var panel: NSPanel?
    private var hide: DispatchWorkItem?
    /// Where the orb's centre sits relative to the panel's bottom-left (the pill grows away from it).
    private static let size = NSSize(width: 360, height: 60)
    private static let orbInset: CGFloat = 30
    private static var snapshotRun: Bool { ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] != nil }

    var windowNumber: Int? { panel?.windowNumber }

    /// Appear at the bottom middle of the screen (where you'd look for a Stop button) until the first click moves it.
    func show(on screen: NSScreen) {
        hide?.cancel()
        let p = ensurePanel(on: screen)
        if !p.isVisible {
            model.state = .acting
            model.flipped = false
            p.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - Self.orbInset, y: screen.visibleFrame.minY + 26))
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
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.32
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            p.animator().setFrameOrigin(origin)
        }
    }

    func update(_ text: String, step: Int, total: Int?) {
        if model.state == .done || model.state == .stopped { model.state = .acting }
        model.text = text; model.step = step; model.total = total
    }

    func listening(_ on: Bool) {
        if on { model.state = .listening } else if model.state == .listening { model.state = .acting }
    }

    /// A step is waiting for the owner's yes (the card is in the notch).
    func waiting(_ reason: String?) {
        if let reason { model.state = .review; model.note = reason } else if model.state == .review { model.state = .acting; model.note = "" }
    }

    /// The job ended: a tick (or a stop sign), then the orb fades.
    func finish(stopped: Bool) {
        guard let p = panel, p.isVisible else { return }
        withAnimation(Theme.spring) { model.state = stopped ? .stopped : .done }
        hide?.cancel()
        let work = DispatchWorkItem { [weak p] in
            guard let p else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.28; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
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
        let host = NSHostingView(rootView: OrbView(model: model, stop: { [weak self] in self?.onStop?() }))
        host.frame = NSRect(origin: .zero, size: Self.size)
        p.contentView = host
        panel = p
        return p
    }
}

@MainActor
final class OrbModel: ObservableObject {
    enum State: Equatable { case acting, listening, review, done, stopped, idle }
    @Published var state: State = .acting
    @Published var text = ""
    @Published var note = ""
    @Published var step = 1
    @Published var total: Int?
    /// Near the right edge the pill opens to the left of the orb.
    @Published var flipped = false
}

struct OrbView: View {
    @ObservedObject var model: OrbModel
    var stop: () -> Void

    @Namespace private var glassSpace

    var body: some View {
        Group {
            if #available(macOS 26, *), GlassSurface<Capsule>.liquid {
                // One glass container: the pill is poured out of the orb and drawn back into it (shared glass IDs).
                // Spacing under the row's gap: orb and pill stay two drops at rest and only flow together while moving.
                GlassEffectContainer(spacing: 6) { row }
            } else { row }
        }
        .padding(.horizontal, 13)
        .frame(width: 360, height: 60)
        .environment(\.layoutDirection, .leftToRight)
        .animation(Theme.spring, value: model.state)
        .animation(Theme.spring, value: model.flipped)
    }

    private var row: some View {
        HStack(spacing: 10) {
            if model.flipped { Spacer(minLength: 0); pill; sphere } else { sphere; pill; Spacer(minLength: 0) }
        }
    }

    private var tint: Color {
        switch model.state {
        case .review: Color(red: 1, green: 0.68, blue: 0.2)
        case .done: Color(red: 0.3, green: 0.85, blue: 0.5)
        case .stopped: Color(red: 0.95, green: 0.3, blue: 0.3)
        default: Theme.accent
        }
    }

    private var sphere: some View {
        OrbSphere(state: model.state, tint: tint, glassID: "orb", space: glassSpace)
            .frame(width: 34, height: 34)
            .contentShape(Circle())
            .onTapGesture { Feedback.tap(); stop() }
            .help("Stop (or move the mouse, or press any key)")
    }

    @ViewBuilder private var pill: some View {
        if model.state == .acting || model.state == .listening || model.state == .review {
            HStack(spacing: 8) {
                if model.state == .acting, let total = model.total, total > 1 {
                    Text("\(min(model.step, total))/\(total)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.5))
                }
                Text(line)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white.opacity(model.state == .listening ? 0.75 : 0.95))
                    .lineLimit(1).truncationMode(.tail)
                    .contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.15), value: line)
                Button(action: { Feedback.tap(); stop() }) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color(red: 0.92, green: 0.26, blue: 0.27)))
                }
                .buttonStyle(.plain)
                .help("Stop")
            }
            .padding(.leading, 12).padding(.trailing, 5)
            .frame(height: 32)
            .frame(maxWidth: 280, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
            .modifier(PillGlass(review: model.state == .review, tint: tint, space: glassSpace))
        }
    }

    private var line: String {
        switch model.state {
        case .listening: "Listening…"
        case .review: model.note.isEmpty ? (OrbHome.enabled ? "Waiting for your yes in the chat" : "Waiting for your yes in the notch") : "Your yes? \(model.note)"
        default: model.text.isEmpty ? "Working…" : model.text
        }
    }
}

/// The sphere: a lit glass ball in the accent colour. Acting: a thin arc circles it. Listening: three bars breathe.
/// Waiting for a yes: amber with a slow pulse. Done: a tick; stopped: a square. Only opacity and rotation animate
/// (no gradient geometry per frame: see the smoothness rules in CLAUDE.md).
/// The pill's glass: real Liquid Glass sharing the orb's container, or the dark capsule before macOS 26.
private struct PillGlass: ViewModifier {
    var review: Bool
    var tint: Color
    var space: Namespace.ID
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), GlassSurface<Capsule>.liquid {
            content
                // Dark enough that white text reads over any app behind it, still glass at the rim.
                .glassEffect(.regular.tint(review ? Color(red: 0.32, green: 0.2, blue: 0.04).opacity(0.78) : Color.black.opacity(0.62)).interactive(), in: Capsule())
                .glassEffectID("pill", in: space)
                .glassEffectTransition(.matchedGeometry)
        } else {
            content
                .background(Capsule().fill(Color(white: 0.06).opacity(0.92)))
                .overlay(Capsule().stroke(review ? tint.opacity(0.55) : .white.opacity(0.13), lineWidth: 0.8))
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
        let busy = state == .acting || state == .listening
        TimelineView(.animation(minimumInterval: busy ? 1 / 60 : 1 / 24)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let breathe = 0.5 + 0.5 * sin(t * (busy ? 4.0 : 1.8))
            ZStack {
                // Halo: brighter and quicker while working.
                Circle().fill(tint).blur(radius: busy ? 11 : 9).opacity((busy ? 0.32 : 0.18) + (busy ? 0.3 : 0.16) * breathe)
                ball(t: t, busy: busy)
                mark(t: t)
            }
        }
        .contentTransition(.symbolEffect(.replace))
    }

    @ViewBuilder private func mark(t: Double) -> some View {
        switch state {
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
            HStack(spacing: 2.5) {
                ForEach(0..<3, id: \.self) { i in
                    let h = 6 + 8 * (0.5 + 0.5 * sin(t * 7 + Double(i) * 1.3))
                    Capsule().fill(.white).frame(width: 2.5, height: h)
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
            let turn = t * (busy ? 220 : 26)
            ZStack {
                Circle().fill(AngularGradient(colors: [tint, Self.cyan, tint, Self.pink, tint], center: .center))
                    .rotationEffect(.degrees(turn))
                    .blur(radius: d * 0.12)
                    .opacity(busy ? 0.95 : 0.8)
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
            core(t: t, busy: busy)
                .glassEffect(.regular.tint(tint.opacity(0.25)).interactive(), in: Circle())
                .glassEffectID(glassID ?? "orb", in: space)
        } else {
            core(t: t, busy: busy)
                .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
        }
    }
}
