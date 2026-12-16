import AppKit
import SwiftUI

/// Black glass, one system for the notch, the lock card and the app window: every surface is the same smoked pane
/// (lit from above, a hairline rim brighter at the top, a hint of colour from below), every control gives the same
/// way under the pointer, and everything arrives with the same liquid motion.
extension Theme {
    /// Content flowing into place: unhurried, no bounce.
    static let liquid = Animation.spring(response: 0.5, dampingFraction: 0.86)
    /// A control answering the pointer.
    static let hover = Animation.easeOut(duration: 0.16)
    /// The glass edge without the accent: for neutral surfaces.
    static let hairline = LinearGradient(colors: [Color.white.opacity(0.30), Color.white.opacity(0.12), Color.white.opacity(0.07)], startPoint: .top, endPoint: .bottom)
    /// The window behind every page: the desktop blurred, smoked to black, a breath of the accent in two corners.
    @MainActor static var backdrop: some View {
        ZStack {
            Frost(material: .hudWindow)
            // Liquid Glass lets the desktop show through like System Settings; the black look keeps it smoked.
            Color.black.opacity(GlassSurface<Capsule>.liquid ? 0.5 : 0.82)
            RadialGradient(colors: [accent.opacity(0.13), .clear], center: .topLeading, startRadius: 0, endRadius: 620)
            RadialGradient(colors: [deep.opacity(0.10), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 520)
        }
    }
}

/// How far a pane sits off the page.
enum GlassLevel {
    /// Sunk in: fields and wells.
    case inset
    /// The everyday card.
    case raised
    /// Lifted, with its own shadow: things you pick up or that sit over content.
    case floating
}

/// One pane of black glass in any shape.
struct GlassSurface<S: InsettableShape>: ViewModifier {
    var shape: S
    var tint: Color?
    var level: GlassLevel = .raised
    var selected = false
    /// Lights up under the pointer, with a soft highlight that follows it.
    var interactive = false
    @State private var hover = false
    @State private var point = CGPoint.zero

    /// Real macOS Liquid Glass (macOS 26+) when the look is Liquid Glass; the hand-drawn black glass otherwise.
    @MainActor static var liquid: Bool {
        if #available(macOS 26, *) { return Prefs.shared.notchLook == .liquid && !Glass.flat }
        return false
    }

    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), Self.liquid { liquidBody(content) } else { blackBody(content) }
    }

    @available(macOS 26, *)
    private func liquidBody(_ content: Content) -> some View {
        let wash: Color? = selected ? Theme.accent.opacity(0.42) : tint.map { $0.opacity(0.24) } ?? (level == .inset ? Color.black.opacity(0.28) : nil)
        return content
            .glassEffect(.regular.tint(wash).interactive(interactive), in: shape)
            .overlay {
                if selected {
                    LinearGradient(colors: [Theme.accent, Theme.accent.opacity(0.5)], startPoint: .top, endPoint: .bottom)
                        .mask(shape.strokeBorder(lineWidth: 1.1)).allowsHitTesting(false)
                }
            }
            .shadow(color: .black.opacity(level == .floating ? 0.3 : 0), radius: 14, y: 6)
            .animation(Theme.snappy, value: selected)
    }

    private func blackBody(_ content: Content) -> some View {
        // Lifted so surfaces stand clear of the panel behind them (they read as glass, not as holes in the dark).
        let top: Double = level == .inset ? 0.07 : hover || selected ? 0.20 : 0.15
        let bottom: Double = level == .inset ? 0.10 : hover || selected ? 0.10 : 0.07
        return content
            .background {
                ZStack {
                    shape.fill(Color.black.opacity(level == .inset ? 0.24 : 0.14))
                    // Gradients are drawn as plain layers and clipped, never as a gradient-filled shape: a filled shape is
                    // painted by the processor again at every size, which is every frame while an answer streams in.
                    LinearGradient(colors: [.white.opacity(top), .white.opacity(bottom)], startPoint: .top, endPoint: .bottom).clipShape(shape)
                    if let tint {
                        RadialGradient(colors: [tint.opacity(selected ? 0.30 : 0.18), .clear], center: .topLeading, startRadius: 0, endRadius: 260).clipShape(shape)
                    }
                    if interactive && hover {
                        GeometryReader { g in
                            shape.fill(RadialGradient(colors: [.white.opacity(0.10), .clear],
                                                      center: UnitPoint(x: point.x / max(g.size.width, 1), y: point.y / max(g.size.height, 1)),
                                                      startRadius: 0, endRadius: max(70, g.size.width * 0.45)))
                        }
                        .transition(.opacity)
                    }
                }
                .shadow(color: .black.opacity(level == .floating ? 0.38 : 0), radius: 12, y: 5)
            }
            .overlay {
                (selected
                    ? LinearGradient(colors: [Theme.accent, Theme.accent.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                    : LinearGradient(colors: [.white.opacity(hover ? 0.42 : 0.30), .white.opacity(0.12), (tint ?? .white).opacity(tint == nil ? 0.08 : 0.22)], startPoint: .top, endPoint: .bottom))
                    .mask(shape.strokeBorder(lineWidth: selected ? 1.2 : 0.6))
                    .allowsHitTesting(false)
            }
            .shadow(color: selected ? Theme.accent.opacity(0.28) : .clear, radius: 9)
            .modifier(PointerLight(on: interactive, hover: $hover, point: $point))
            .animation(Theme.hover, value: hover)
            .animation(Theme.snappy, value: selected)
    }
}

/// Follows the pointer only where it's wanted, so plain panes cost nothing.
private struct PointerLight: ViewModifier {
    var on: Bool
    @Binding var hover: Bool
    @Binding var point: CGPoint
    func body(content: Content) -> some View {
        if on {
            content.onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let p): point = p; if !hover { hover = true }
                case .ended: hover = false
                }
            }
        } else { content }
    }
}

extension View {
    /// A rounded pane of black glass behind this view.
    func glass(_ radius: CGFloat = 14, tint: Color? = nil, level: GlassLevel = .raised, selected: Bool = false, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), tint: tint, level: level, selected: selected, interactive: interactive))
    }
    /// A pill of black glass behind this view.
    func glassCapsule(tint: Color? = nil, level: GlassLevel = .raised, selected: Bool = false, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: Capsule(), tint: tint, level: level, selected: selected, interactive: interactive))
    }
    /// A disc of black glass behind this view.
    func glassCircle(tint: Color? = nil, level: GlassLevel = .raised, interactive: Bool = false) -> some View {
        modifier(GlassSurface(shape: Circle(), tint: tint, level: level, interactive: interactive))
    }
    /// Arrives like a drop settling: out of a soft blur, a touch low and small, each one a beat after the last.
    func liquidIn(_ index: Int = 0, base: Double = 0) -> some View { modifier(LiquidIn(delay: base + Double(index) * 0.045)) }
    /// A slow band of light crossing the text while something is in progress.
    func shimmer(_ on: Bool = true) -> some View { modifier(TextShimmer(on: on)) }
}

struct LiquidIn: ViewModifier {
    var delay: Double
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .blur(radius: shown ? 0 : 7)
            .scaleEffect(shown ? 1 : 0.94, anchor: .leading)
            .offset(y: shown ? 0 : 7)
            .onAppear {
                withAnimation(Theme.liquid.delay(delay)) { shown = true }
                // The animation can be cut short (a scroll, a parent's own animation) and leave the row invisible: the
                // playlist card's rows were blank in Chats. Make sure it ends shown.
                DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.7) { if !shown { shown = true } }
            }
    }
}

struct TextShimmer: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        if on {
            content.overlay {
                TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                    LinearGradient(stops: [.init(color: .clear, location: max(0, t - 0.25)), .init(color: .white.opacity(0.85), location: t), .init(color: .clear, location: min(1, t + 0.25))],
                                   startPoint: .leading, endPoint: .trailing)
                        .blendMode(.plusLighter)
                }
                .mask(content)
                .allowsHitTesting(false)
            }
        } else { content }
    }
}

extension AnyTransition {
    /// One thing replacing another in place: the old melts away as the new comes into focus.
    static var liquid: AnyTransition {
        .asymmetric(insertion: .modifier(active: Melt(on: true, rise: 8), identity: Melt(on: false, rise: 8)).animation(Theme.liquid),
                    removal: .modifier(active: Melt(on: true, rise: -4), identity: Melt(on: false, rise: -4)).animation(.easeIn(duration: 0.13)))
    }
}

private struct Melt: ViewModifier {
    var on: Bool
    var rise: CGFloat
    func body(content: Content) -> some View {
        content.opacity(on ? 0 : 1).blur(radius: on ? 8 : 0).offset(y: on ? rise : 0).scaleEffect(on ? 0.97 : 1)
    }
}

/// The switch, in glass: a smoked track that fills with the accent, and a knob that stretches as it's pressed and
/// slides like a bead of liquid.
struct GlassSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Knob(configuration: configuration) }

    private struct Knob: View {
        let configuration: Configuration
        @State private var pressed = false
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            let on = configuration.isOn
            HStack(spacing: 8) {
                configuration.label
                ZStack(alignment: on ? .trailing : .leading) {
                    Capsule().fill(Color.black.opacity(0.45))
                    Capsule().fill(LinearGradient(colors: [.white.opacity(0.05), .white.opacity(0.11)], startPoint: .top, endPoint: .bottom))
                    Capsule().fill(Theme.glow).opacity(on ? 1 : 0)
                    Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(on ? 0.45 : 0.16), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6)
                    Capsule()
                        .fill(LinearGradient(colors: [.white, Color(white: 0.84)], startPoint: .top, endPoint: .bottom))
                        .frame(width: pressed ? 23 : 18, height: 18)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        .padding(2)
                }
                .frame(width: 40, height: 22)
                .shadow(color: on ? Theme.accent.opacity(hover ? 0.55 : 0.32) : .clear, radius: hover ? 8 : 5)
                .contentShape(Capsule())
                .onHover { hover = $0 }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !pressed { pressed = true } }
                    .onEnded { v in
                        pressed = false
                        if abs(v.translation.width) < 30 && abs(v.translation.height) < 30 { configuration.isOn.toggle(); Feedback.toggle(configuration.isOn) }
                    })
            }
            .opacity(enabled ? 1 : 0.45)
            .animation(.spring(response: 0.3, dampingFraction: 0.72), value: on)
            .animation(Theme.snappy, value: pressed)
            .animation(Theme.hover, value: hover)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(on ? "On" : "Off")
        }
    }
}

/// A row that lights softly under the pointer, so you always know what a click will hit.
struct HoverGlow: ViewModifier {
    var radius: CGFloat = 9
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(hover ? 0.06 : 0)))
            .onHover { hover = $0 }
            .animation(Theme.hover, value: hover)
    }
}

/// Where an answer came from, as it's found: what Shua searched for and each page it opened.
struct Source: Equatable, Identifiable, Hashable, Codable {
    enum Kind: String, Codable { case search, page }
    var kind: Kind
    /// The search words, or the page's address.
    var value: String
    /// A name for the page when Shua gave one (a link in its answer).
    var title: String?
    var id: String { kind.rawValue + value }

    var host: String {
        guard kind == .page, let h = URL(string: value)?.host else { return value }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
    var label: String { kind == .search ? value : (title.map { "\($0) · \(host)" } ?? host) }

    /// Links written in an answer ([name](https://…)), in order, each address once.
    static func links(in text: String) -> [Source] {
        guard let re = try? NSRegularExpression(pattern: #"\[([^\]\n]{1,80})\]\((https?://[^)\s]+)\)"#) else { return [] }
        let ns = text as NSString
        var seen = Set<String>(), out: [Source] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let url = ns.substring(with: m.range(at: 2))
            if seen.insert(url).inserted { out.append(Source(kind: .page, value: url, title: ns.substring(with: m.range(at: 1)))) }
        }
        return out
    }
}

/// The research trail under a question: searches and pages flow in one by one, and a page opens on a click.
struct SourceTrail: View {
    var sources: [Source]
    var locked = false
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(sources.enumerated()), id: \.element.id) { _, s in
                        SourceChip(source: s, locked: locked).id(s.id).liquidIn()
                    }
                    Color.clear.frame(width: 14, height: 1).id("end")
                }
                .padding(.vertical, 2)
            }
            .onChange(of: sources.count) { _, _ in withAnimation(Theme.liquid) { proxy.scrollTo("end", anchor: .trailing) } }
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.93), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
    }
}

struct SourceChip: View {
    var source: Source
    var locked = false
    var body: some View {
        Button {
            guard !locked, source.kind == .page, let u = URL(string: source.value), u.scheme == "https" || u.scheme == "http" else { return }
            NSWorkspace.shared.open(u)
        } label: {
            HStack(spacing: 5) {
                if source.kind == .search {
                    Image(systemName: "magnifyingglass").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.dim)
                } else {
                    // The site's initial on its own colour: a favicon without asking anyone for one.
                    Text(String(source.host.prefix(1)).uppercased())
                        .font(.system(size: 8.5, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                        .frame(width: 14, height: 14)
                        .background(Circle().fill(Self.color(for: source.host)))
                }
                Text(source.label).font(Theme.font(11, .medium)).foregroundStyle(Theme.ink.opacity(0.88)).lineLimit(1).fixedSize()
                if source.kind == .page && !locked { Image(systemName: "arrow.up.right").font(.system(size: 7.5, weight: .heavy)).foregroundStyle(Theme.dim) }
            }
            .padding(.leading, source.kind == .page ? 5 : 9).padding(.trailing, 9).frame(height: 24)
            .glassCapsule(interactive: source.kind == .page && !locked)
        }
        .buttonStyle(PressStyle())
        .disabled(source.kind == .search || locked)
        .help(source.kind == .page ? source.value : "Searched for “\(source.value)”")
    }

    /// The same site always gets the same colour.
    static func color(for host: String) -> Color {
        let n = host.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value }
        return Color(hue: Double(n % 360) / 360, saturation: 0.55, brightness: 0.78)
    }
}

/// A slider in glass: a sunk track, a lit fill, and a knob that swells as you take hold of it.
struct GlassSlider<V: BinaryFloatingPoint>: View {
    @Binding var value: V
    var range: ClosedRange<V>
    @State private var dragging = false
    @State private var hover = false

    init(value: Binding<V>, in range: ClosedRange<V>) { _value = value; self.range = range }

    var body: some View {
        GeometryReader { g in
            let knob: CGFloat = 18
            let span = max(1, g.size.width - knob)
            let frac = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let x = span * min(max(frac, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.45)).frame(height: 5)
                Capsule().fill(Color.white.opacity(0.10)).frame(height: 5)
                Capsule().fill(Theme.glow).frame(width: x + knob / 2, height: 5)
                    .shadow(color: Theme.accent.opacity(dragging ? 0.7 : 0.35), radius: dragging ? 6 : 3)
                Circle()
                    .fill(LinearGradient(colors: [.white, Color(white: 0.84)], startPoint: .top, endPoint: .bottom))
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .scaleEffect(dragging ? 1.18 : hover ? 1.08 : 1)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    dragging = true
                    let f = min(max((v.location.x - knob / 2) / span, 0), 1)
                    // A tick you feel at every tenth, and at each end.
                    let was = Double((value - range.lowerBound) / (range.upperBound - range.lowerBound))
                    if Int(was * 10 + 0.0001) != Int(Double(f) * 10 + 0.0001) { Feedback.detent() }
                    value = range.lowerBound + V(f) * (range.upperBound - range.lowerBound)
                }
                .onEnded { _ in dragging = false })
        }
        .frame(height: 22)
        .onHover { hover = $0 }
        .animation(Theme.snappy, value: dragging)
        .animation(Theme.hover, value: hover)
        .accessibilityElement()
        .accessibilityValue(Text(String(format: "%.2f", Double(value))))
        .accessibilityAdjustableAction { way in
            let step = (range.upperBound - range.lowerBound) / 20
            value = min(range.upperBound, max(range.lowerBound, way == .increment ? value + step : value - step))
        }
    }
}

/// A segmented choice in glass: one lit pane that slides to what you pick.
struct GlassSegments<T: Hashable>: View {
    @Binding var selection: T
    var options: [(value: T, name: String)]
    @Namespace private var space
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let on = o.value == selection
                Button { if !on { Feedback.tap() }; withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) { selection = o.value } } label: {
                    Text(o.name).font(Theme.font(12, on ? .semibold : .medium)).foregroundStyle(on ? Theme.ink : Theme.dim)
                        .lineLimit(1).frame(maxWidth: .infinity).frame(height: 24)
                        .background { if on { Color.clear.glassCapsule(tint: Theme.accent, selected: true).matchedGeometryEffect(id: "on", in: space) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(2)
        .glassCapsule(level: .inset)
    }
}

/// A speech bubble: yours on the right, filled with the accent; Shua's on the left, in glass. The corner nearest
/// the speaker is tighter, so who said what reads at a glance.
struct Bubble: ViewModifier {
    var mine: Bool
    func body(content: Content) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 17, bottomLeadingRadius: mine ? 17 : 5, bottomTrailingRadius: mine ? 5 : 17, topTrailingRadius: 17, style: .continuous)
        if mine {
            content
                .background {
                    ZStack {
                        shape.fill(Color.black.opacity(0.25))
                        LinearGradient(colors: [Theme.accent.opacity(0.42), Theme.deep.opacity(0.30)], startPoint: .topLeading, endPoint: .bottomTrailing).clipShape(shape)
                    }
                }
                .overlay(LinearGradient(colors: [.white.opacity(0.32), Theme.accent.opacity(0.25)], startPoint: .top, endPoint: .bottom).mask(shape.strokeBorder(lineWidth: 0.6)).allowsHitTesting(false))
        } else {
            content.modifier(GlassSurface(shape: shape, tint: nil, level: .raised))
        }
    }
}

extension View {
    func bubble(mine: Bool) -> some View { modifier(Bubble(mine: mine)) }
}

/// A pop-up choice in black glass, in place of the system's grey pop-up button.
struct GlassMenu<T: Hashable>: View {
    @Binding var selection: T
    var options: [(value: T, name: String)]
    init(selection: Binding<T>, options: [(T, String)]) { _selection = selection; self.options = options.map { (value: $0.0, name: $0.1) } }
    var body: some View {
        Menu {
            ForEach(options, id: \.value) { o in
                Button { selection = o.value } label: { if o.value == selection { Label(o.name, systemImage: "checkmark") } else { Text(o.name) } }
            }
        } label: {
            HStack(spacing: 6) {
                Text(options.first { $0.value == selection }?.name ?? "").font(Theme.font(12.5, .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 11).frame(height: 26)
            .glassCapsule(interactive: true)
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
    }
}
