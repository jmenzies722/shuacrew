import AppKit
import SwiftUI

/// Shua's face: a dark visor with two amber eyes. They blink now and then, glance side to side while Shua works,
/// open with your voice while it listens, and pulse while it speaks.
struct ShuaFace: View {
    var activity: NotchModel.Activity
    var level: Float
    var size: CGFloat = 22
    @State private var blink = false
    @State private var glance: CGFloat = 0
    @State private var pulse = false

    var body: some View {
        let listening = activity == .listening, speaking = activity == .speaking
        let thinking: Bool = { if case .thinking = activity { return true } else { return false } }()
        let open = listening ? 1 + CGFloat(level) * 0.9 : speaking ? (pulse ? 1.25 : 0.85) : 1
        ZStack {
            Capsule()
                .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
                .overlay(Capsule().strokeBorder(Theme.accent.opacity(activity == .idle ? 0.18 : 0.55), lineWidth: 0.8))
                .shadow(color: Theme.deep.opacity(activity == .idle ? 0 : 0.55), radius: activity == .idle ? 0 : 6)
            HStack(spacing: size * 0.2) {
                eye(open)
                eye(open)
            }
            .offset(x: glance * size * 0.12)
        }
        .frame(width: size * 1.45, height: size * 0.82)
        .onAppear { scheduleBlink() }
        .onChange(of: thinking) { _, on in
            if on { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { glance = 1 } }
            else { withAnimation(.easeOut(duration: 0.2)) { glance = 0 } }
        }
        .onChange(of: speaking) { _, on in
            if on { withAnimation(.easeInOut(duration: 0.32).repeatForever(autoreverses: true)) { pulse = true } }
            else { withAnimation(.easeOut(duration: 0.2)) { pulse = false } }
        }
    }

    private func eye(_ open: CGFloat) -> some View {
        Capsule()
            .fill(Theme.glow)
            .frame(width: size * 0.22, height: blink ? size * 0.04 : size * 0.26 * open)
            .shadow(color: Theme.accent.opacity(0.9), radius: 3)
            .animation(.easeOut(duration: 0.09), value: blink)
            .animation(.easeOut(duration: 0.08), value: open)
    }

    private func scheduleBlink() {
        DispatchQueue.main.asyncAfter(deadline: .now() + .random(in: 2.5...5.5)) {
            blink = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { blink = false; scheduleBlink() }
        }
    }
}

/// Five bars: your voice while listening, a soft wave while Shua speaks or music plays, a sweep while it works.
struct Bars: View {
    var activity: NotchModel.Activity
    var level: Float
    var music: Bool
    var tint: Color? = nil
    @ObservedObject private var levels = MusicLevels.shared
    var body: some View {
        // Live music needs no clock of its own: the meter's own updates redraw the bars.
        TimelineView(.animation(minimumInterval: 1 / 60, paused: (activity == .idle && !music) || livePlaying)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(0..<5, id: \.self) { i in
                    Capsule()
                        .fill(activity == .idle ? AnyShapeStyle(tint ?? Color.white.opacity(0.75)) : AnyShapeStyle(Theme.glow))
                        .frame(width: 3, height: height(i, t))
                }
            }
            .frame(height: 16)
        }
    }
    private func height(_ i: Int, _ t: Double) -> CGFloat {
        switch activity {
        case .listening: return 3 + CGFloat(level) * 13 * CGFloat(0.55 + 0.45 * Self.flow(i, t, speed: 4.2))
        case .speaking: return 4 + 10 * CGFloat(Self.flow(i, t, speed: 3.4))
        case .thinking: return 3 + 9 * CGFloat(max(0, sin(t * 5 - Double(i) * 0.7)))
        case .idle:
            guard music else { return 3 }
            if livePlaying { return 3 + 13 * CGFloat(levels.bands[Self.order[i]]) }
            return 3 + 10 * CGFloat(Self.flow(i, t, speed: 2.2))
        }
    }

    private var livePlaying: Bool { activity == .idle && music && levels.live }
    /// Bass in the middle, treble at the edges: the row breathes out from the centre like a speaker cone.
    private static let order = [3, 1, 0, 2, 4]

    /// 0…1, smooth everywhere: two sine waves at unrelated speeds travelling across the bars, so the row ripples
    /// like a wave instead of every bar bouncing off the floor (abs(sin) has a hard corner at zero, which reads as a pulse).
    static func flow(_ i: Int, _ t: Double, speed: Double) -> Double {
        let x = Double(i)
        let a = 0.5 + 0.5 * sin(t * speed - x * 0.85)
        let b = 0.5 + 0.5 * sin(t * speed * 1.618 + x * 1.37 + 1.1)
        return 0.15 + 0.85 * (0.62 * a + 0.38 * b)
    }
}

struct NotchView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        let size = m.size
        let shape = NotchShape(top: m.mode == .rest ? 6 : 12, bottom: m.bottomRadius)
        ZStack(alignment: .top) {
            if musicEars, let p = m.playing {
                // The beat, glowing out from under the notch in the song's colour.
                TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                    let beat = MusicLevels.shared.pulse(ctx.date.timeIntervalSinceReferenceDate)
                    shape.fill(p.tint)
                        .frame(width: size.width, height: size.height)
                        .blur(radius: 6 + 6 * beat)
                        .opacity(0.25 + 0.4 * beat)
                        .scaleEffect(x: 1 + 0.02 * beat, y: 1 + 0.12 * beat, anchor: .top)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
            if m.gaze > 0 && m.mode == .rest {
                // Look to talk: the notch warms as you look at it, and the glow drips down into listening at full.
                shape.fill(Theme.glow)
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 3 + 9 * m.gaze)
                    .opacity(0.25 + 0.6 * m.gaze)
                    .scaleEffect(x: 1 + 0.08 * m.gaze, y: 1 + 0.55 * m.gaze, anchor: .top)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            if m.dropHover && m.mode == .rest {
                shape.fill(Theme.accent).frame(width: size.width, height: size.height).blur(radius: 10).opacity(0.55).transition(.opacity)
            }
            Glass(frosted: m.mode != .rest, solidTop: m.notch.height / max(size.height, 1), look: prefs.notchLook)
                .clipShape(shape)
                .overlay {
                    // The cover's colour, glowing up softly from below while music shows.
                    if m.mode != .rest, let p = m.playing {
                        RadialGradient(colors: [p.tint.opacity(m.mode == .peek ? 0.26 : 0.14), .clear], center: .bottomLeading, startRadius: 0, endRadius: size.width * 0.75)
                            .clipShape(shape)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .overlay(shape.stroke(Theme.rim, lineWidth: 1).opacity(m.mode == .rest || !prefs.notchOutline ? 0 : 1))
                .shadow(color: .black.opacity(m.mode == .rest || !prefs.notchShadow ? 0 : 0.45), radius: 24, y: 10) // one soft neutral shadow
            VStack(spacing: 0) {
                header
                    .frame(height: m.notch.height)
                if m.mode == .peek, let lesson = m.lookLesson { LookLessonCard(lesson: lesson).transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top))) }
                else if m.mode == .peek { PeekCard(m: m).transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top))) }
                if m.mode == .open { OpenPanel(m: m).transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top))) }
            }
            .padding(.horizontal, m.mode == .rest ? 0 : 12 + 12)
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
        }
        .frame(width: size.width, height: size.height)
        .animation(Theme.spring, value: m.mode)
        .animation(Theme.spring, value: m.live)
        .animation(Theme.spring, value: m.turns.isEmpty)
        .animation(Theme.spring, value: m.playing == nil)
        .animation(Theme.spring, value: m.talkHeight)
        .animation(Theme.spring, value: m.dropHover)
        .animation(.easeOut(duration: 0.18), value: m.gaze)
        .animation(Theme.spring, value: m.lookLesson)
        .animation(Theme.spring, value: m.timer)
        .animation(Theme.spring, value: m.attachments)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .id(prefs.accent) // a new accent repaints everything
    }

    private var showsEars: Bool { m.mode != .rest || m.live }
    /// Resting with music on and Shua quiet: the ears are the song (cover left, its beat right), like a living island.
    private var musicEars: Bool { prefs.musicEars && m.mode == .rest && m.activity == .idle && m.playing?.playing == true }

    /// The row level with the camera housing. Resting, each ear holds one thing, centred in it; open, the left side has
    /// Shua and what it's doing, the right side the buttons. Nothing is ever drawn behind the camera.
    private var header: some View {
        let resting = m.mode == .rest
        return HStack(spacing: 0) {
            HStack(spacing: 8) {
                if showsEars { leftEar.transition(.opacity.combined(with: .scale(scale: 0.6))) }
                if m.mode == .open {
                    Text(m.statusLine).font(Theme.font(12, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                        .contentTransition(.opacity).transition(.opacity)
                }
            }
            .frame(width: resting ? NotchModel.ear : nil, alignment: resting ? .center : .leading)
            .frame(maxWidth: resting ? nil : .infinity, alignment: .leading)
            Color.clear.frame(width: m.notch.width - (resting ? 0 : 16))
            HStack(spacing: 2) {
                if m.mode == .open {
                    IconButton(symbol: m.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", help: m.muted ? "Unmute Shua" : "Mute Shua") { m.muted.toggle() }
                    IconButton(symbol: "bubble.left.and.bubble.right.fill", help: "All chats, in the ShuaCrew app") { m.openChats() }
                    IconButton(symbol: "square.and.pencil", help: "New conversation") { m.newChat() }
                    IconButton(symbol: "gearshape.fill", help: "Settings") { m.openSettings() }
                    IconButton(symbol: "xmark", help: "Close (Esc)") { m.close() }
                } else if m.mode == .peek {
                    PeekStatus()
                    IconButton(symbol: "bubble.left.fill", help: "Chat with Shua (⌥Space)") { m.open() }
                } else if m.dropHover {
                    Image(systemName: "plus").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.accent)
                } else if let timer = m.timer, m.activity == .idle {
                    TimerText(timer: timer, size: 12)
                } else if showsEars {
                    Bars(activity: m.activity, level: m.level, music: m.playing?.playing == true, tint: m.playing?.tint)
                }
            }
            .fixedSize() // the buttons keep their size; the status text on the left gives way first
            .transition(.opacity)
            .frame(width: resting ? NotchModel.ear : nil, alignment: .center)
            .frame(maxWidth: resting ? nil : .infinity, alignment: .trailing)
        }
        .frame(width: resting ? m.size.width : nil)
        .padding(.top, 1)
    }

    @ViewBuilder private var leftEar: some View {
        if m.mode == .rest && m.dropHover {
            Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.glow)
                .symbolEffect(.bounce, options: .repeating)
        } else if musicEars, let p = m.playing {
            TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                let beat = MusicLevels.shared.pulse(ctx.date.timeIntervalSinceReferenceDate)
                CoverArt(image: p.art, size: 22, radius: 6)
                    .scaleEffect(1 + beat * 0.07)
                    .shadow(color: p.tint.opacity(0.35 + 0.45 * beat), radius: 2 + 5 * beat)
            }
        } else if m.mode == .rest, let timer = m.timer, m.activity == .idle {
            TimerRing(timer: timer, size: 16)
        } else if m.mode == .peek {
            Button(action: m.talk) { ShuaFace(activity: m.activity, level: m.level, size: 19) }
                .buttonStyle(PressStyle()).help("Talk to Shua (hold ⌃⌥)")
        } else {
            ShuaFace(activity: m.activity, level: m.level, size: m.mode == .rest ? 17 : 19)
                .overlay(alignment: .topTrailing) {
                    // Shua is looking through the camera right now.
                    if m.cameraOn { Circle().fill(Color.green).frame(width: 6, height: 6).shadow(color: .green, radius: 4).offset(x: 5, y: -3).transition(.scale) }
                }
        }
    }
}

/// Beside the camera while peeking: the battery, quietly.
struct PeekStatus: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            if let b = Battery.read() {
                HStack(spacing: 4) {
                    Text("\(b.percent)%").font(Theme.font(11, .semibold)).monospacedDigit()
                    Image(systemName: b.charging ? "battery.100percent.bolt" : b.percent > 60 ? "battery.75percent" : b.percent > 25 ? "battery.50percent" : "battery.25percent")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(b.percent <= 20 && !b.charging ? Color.orange : Theme.dim)
            }
        }
    }
}

/// Dark frosted glass: the desktop blurred behind it, smoked nearly black, with a cool blue sheen. The strip level with
/// the camera stays solid black so the shape still melts into the hardware notch.
struct Glass: View {
    var frosted: Bool
    var solidTop: CGFloat
    var look: Prefs.NotchLook = .glass
    /// Off-screen renders (layout proofs) can't draw the system blur; they get the tint alone.
    static var flat = false
    var body: some View {
        ZStack {
            Color.black
            if frosted && look != .black {
                if !Self.flat { Frost().transition(.opacity) }
                LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: min(0.9, solidTop)),
                    .init(color: .black.opacity(0.66), location: min(0.95, solidTop + 0.22)),
                    .init(color: Color(red: 0.01, green: 0.02, blue: 0.06).opacity(0.80), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Theme.deep.opacity(look == .tinted ? 0.42 : 0.20), .clear], center: .bottomTrailing, startRadius: 0, endRadius: look == .tinted ? 420 : 340)
                RadialGradient(colors: [Theme.accent.opacity(look == .tinted ? 0.20 : 0.08), .clear], center: .topLeading, startRadius: 0, endRadius: 260)
            }
        }
    }
}

/// The system's behind-window blur.
struct Frost: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// Buttons that give under your finger: a quick squash and spring back.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(Theme.snappy, value: configuration.isPressed)
    }
}

struct CoverArt: View {
    var image: NSImage?
    var size: CGFloat
    var radius: CGFloat
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else { ZStack { Color.white.opacity(0.1); Image(systemName: "music.note").font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(Theme.dim) } }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
    }
}

struct IconButton: View {
    var symbol: String
    var help: String
    var tint: Color = Theme.dim
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(hover ? Theme.ink : tint)
                .frame(width: 24, height: 22)
                .background(RoundedRectangle(cornerRadius: 7).fill(hover ? Theme.faint : .clear))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover = $0 }
    }
}

// MARK: - Peek: what's playing (with real controls), or the time and what's next

struct PeekCard: View {
    @ObservedObject var m: NotchModel
    var body: some View {
        Group {
            if let p = m.playing { music(p) } else { idle }
        }
        .padding(.top, 6)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func music(_ p: NotchModel.Playing) -> some View {
        PlayerCard(p: p, m: m, place: .notch).padding(.top, 2)
    }

    private var idle: some View {
        VStack(spacing: 12) {
            idleTop
            QuickActions(m: m)
        }
    }

    private var idleTop: some View {
        HStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                VStack(alignment: .leading, spacing: 0) {
                    Text(ctx.date, format: .dateTime.hour().minute()).font(Theme.font(24, .semibold)).foregroundStyle(Theme.ink).monospacedDigit()
                    Text(ctx.date, format: .dateTime.weekday(.wide).month(.abbreviated).day()).font(Theme.font(11.5, .medium)).foregroundStyle(Theme.dim)
                }
            }
            Spacer(minLength: 8)
            Button(action: m.open) {
                HStack(spacing: 8) {
                    Image(systemName: "sparkle").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.accent)
                    Text("Ask Shua").font(Theme.font(12.5, .semibold)).foregroundStyle(Theme.ink)
                    Text("⌥Space").font(Theme.font(10.5, .medium)).foregroundStyle(Theme.dim)
                }
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Capsule().fill(Color.white.opacity(0.09)))
            }
            .buttonStyle(PressStyle())
            Button(action: m.talk) {
                Image(systemName: "waveform").font(.system(size: 14, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 34, height: 34).background(Circle().fill(Theme.glow))
                    .shadow(color: Theme.deep.opacity(0.5), radius: 8)
            }
            .buttonStyle(PressStyle()).help("Talk (or hold ⌃⌥)")
        }
    }
}

/// A transport button: icon only, brightens on hover, squashes when pressed, and swaps its symbol smoothly.
struct Control: View {
    var symbol: String
    var size: CGFloat
    var width: CGFloat = 30
    var tint: Color = Theme.ink.opacity(0.9)
    var help: String
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(tint)
                .brightness(hover ? 0.15 : 0)
                .frame(width: width, height: 32)
                .background(Circle().fill(Color.white.opacity(hover ? 0.08 : 0)).frame(width: 30, height: 30))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(help)
        .onHover { hover = $0 }
    }
}

/// Where the song is: thin at rest, thicker with a knob under the pointer; drag or click anywhere to jump there.
struct Scrubber: View {
    var p: NotchModel.Playing
    var seek: (Double) -> Void
    @State private var dragging: Double?
    @State private var hover = false
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let t = dragging ?? p.elapsed(at: ctx.date)
            let frac = p.duration > 0 ? min(1, max(0, t / p.duration)) : 0
            let active = hover || dragging != nil
            HStack(spacing: 9) {
                Text(Theme.clock(t)).font(.system(size: 10, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Theme.dim).frame(width: 32, alignment: .trailing)
                GeometryReader { g in
                    let w = g.size.width
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.14))
                        Capsule().fill(LinearGradient(colors: [p.tint.opacity(0.75), p.tint], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(active ? 6 : 4, w * frac))
                    }
                    .frame(width: w, height: active ? 6 : 4)
                    .overlay(alignment: .leading) {
                        Circle().fill(Color.white).frame(width: 11, height: 11)
                            .shadow(color: .black.opacity(0.4), radius: 2)
                            .offset(x: w * frac - 5.5)
                            .scaleEffect(active ? 1 : 0.01)
                            .opacity(active ? 1 : 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in dragging = min(1, max(0, v.location.x / w)) * p.duration }
                        .onEnded { v in
                            let s = min(1, max(0, v.location.x / w)) * p.duration
                            seek(s)
                            dragging = nil
                        })
                }
                .frame(height: 14)
                .disabled(p.duration <= 0)
                Text("-" + Theme.clock(max(0, p.duration - t))).font(.system(size: 10, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Theme.dim).frame(width: 36, alignment: .leading)
            }
            .animation(Theme.snappy, value: active)
        }
        .onHover { hover = $0 }
    }
}

// MARK: - Open: the conversation and the input

/// One-tap things Shua can do with whatever you're on: the selection, the screen, a focus timer.
struct QuickActions: View {
    @ObservedObject var m: NotchModel
    private let actions: [(String, String, String)] = [
        ("text.magnifyingglass", "Explain", "Explain this simply."),
        ("doc.text", "Summarize", "Summarize what's on my screen in three short lines."),
        ("character.bubble", "Translate", "Translate this into English (or into Spanish if it's already English)."),
        ("timer", "Focus 25", "Start a 25 minute focus timer."),
    ]
    var body: some View {
        HStack(spacing: 6) {
            // A running timer takes the focus chip's place, so the row never overflows and truncates labels.
            ForEach(actions.filter { m.timer == nil || $0.0 != "timer" }, id: \.1) { a in
                Chip(symbol: a.0, text: a.1) { m.submit(a.2) }
            }
            if let t = m.timer {
                Button(action: m.cancelTimer) {
                    HStack(spacing: 5) { TimerRing(timer: t, size: 12); TimerText(timer: t, size: 11.5) }
                        .padding(.horizontal, 9).frame(height: 28).background(Capsule().fill(Theme.accent.opacity(0.16)))
                }
                .buttonStyle(PressStyle()).help("\(t.label): click to cancel")
            }
            Spacer(minLength: 0)
        }
    }
}

/// Files dropped on the notch, going with your next question.
struct Attachments: View {
    @ObservedObject var m: NotchModel
    var body: some View {
        HStack(spacing: 6) {
            ForEach(m.attachments, id: \.self) { url in
                HStack(spacing: 5) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 15, height: 15)
                    Text(url.lastPathComponent).font(Theme.font(11, .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                    Button { m.attachments.removeAll { $0 == url } } label: {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.dim)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 8).frame(height: 24)
                .background(Capsule().fill(Color.white.opacity(0.08)))
            }
            Spacer(minLength: 0)
        }
    }
}

struct OpenPanel: View {
    @ObservedObject var m: NotchModel
    var body: some View {
        VStack(spacing: 10) {
            if let p = m.playing { NowStrip(m: m, p: p).frame(height: 30).transition(.opacity) }
            if m.turns.isEmpty {
                Suggestions(m: m).frame(height: 28)
            } else {
                Conversation(m: m).frame(height: min(max(m.talkHeight, 40), m.answerLimit))
            }
            if !m.attachments.isEmpty { Attachments(m: m).frame(height: 24).transition(.opacity.combined(with: .move(edge: .bottom))) }
            InputBar(m: m)
        }
        .padding(.top, 8)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Music while you talk to Shua: one slim row, the controls still in reach.
struct NowStrip: View {
    @ObservedObject var m: NotchModel
    var p: NotchModel.Playing
    var body: some View {
        HStack(spacing: 9) {
            Button(action: m.openPlayer) { CoverArt(image: p.art, size: 26, radius: 6) }.buttonStyle(PressStyle()).help("Open \(p.app)")
            (Text(p.title).foregroundStyle(Theme.ink) + Text("  ·  \(p.artist)").foregroundStyle(Theme.dim))
                .font(Theme.font(12, .medium)).lineLimit(1)
            Spacer(minLength: 6)
            Bars(activity: .idle, level: 0, music: p.playing, tint: p.tint).scaleEffect(0.8)
            Control(symbol: p.playing ? "pause.fill" : "play.fill", size: 13, width: 28, help: p.playing ? "Pause" : "Play") { m.media("toggle") }
            Control(symbol: "forward.fill", size: 11, width: 26, help: "Next") { m.media("next") }
        }
        .padding(.leading, 4).padding(.trailing, 2)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

struct Suggestions: View {
    @ObservedObject var m: NotchModel
    private let ideas: [(String, String)] = [
        ("eye", "What's on my screen?"), ("calendar", "What's next today?"), ("music.note", "Play something chill"),
        ("folder", "Tidy my Downloads"), ("moon", "Dark mode on"), ("doc.text.magnifyingglass", "Summarize this page"),
    ]
    var body: some View {
        // Only whole chips: the ones that don't fit are left out rather than cut off at the edge.
        FitRow(spacing: 6) {
            ForEach(ideas, id: \.1) { idea in Chip(symbol: idea.0, text: idea.1) { m.submit(idea.1) } }
        }
    }
}

/// A single row that shows its children in order and drops (hides) every one from the first that wouldn't fit.
struct FitRow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width + spacing }, height: height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var full = false
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if full || x + size.width > bounds.maxX + 0.5 {
                full = true
                view.place(at: CGPoint(x: -10_000, y: bounds.midY), anchor: .leading, proposal: .zero) // off-panel, unclickable
                continue
            }
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
            x += size.width + spacing
        }
    }
}

struct Chip: View {
    var symbol: String
    var text: String
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.accent)
                Text(text).font(Theme.font(12, .medium)).foregroundStyle(Theme.ink.opacity(0.9)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 11).frame(height: 28)
            .background(Capsule().fill(hover ? Color.white.opacity(0.13) : Color.white.opacity(0.07)))
        }
        .buttonStyle(PressStyle())
        .onHover { hover = $0 }
    }
}

private struct TalkHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct Conversation: View {
    @ObservedObject var m: NotchModel
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(m.turns.suffix(1)) { turn in TurnView(turn: turn, m: m).id(turn.id) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.vertical, 4)
                .background(GeometryReader { g in Color.clear.preference(key: TalkHeight.self, value: g.size.height) })
            }
            .onChange(of: m.turns.last?.reply) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: m.turns.count) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: m.turns.last?.confirm) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
        .onPreferenceChange(TalkHeight.self) { h in Task { @MainActor in if abs(m.talkHeight - h) > 0.5 { m.talkHeight = h } } }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom))
    }
}

struct TurnView: View {
    var turn: NotchModel.Turn
    @ObservedObject var m: NotchModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if turn.asked.isEmpty {
                // Shua spoke first (a reminder, a meeting, a finished task).
                Label("Shua", systemImage: "bell.fill").font(Theme.font(11.5, .semibold)).foregroundStyle(Theme.accent)
            } else {
            HStack {
                Spacer(minLength: 60)
                HStack(spacing: 6) {
                    if turn.spoken { Image(systemName: "waveform").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent) }
                    if turn.looked { Image(systemName: "eye.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent) }
                    Text(turn.asked).font(Theme.font(13, .medium)).foregroundStyle(Theme.ink).textSelection(.enabled)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.11)))
            }
            }
            if !turn.steps.isEmpty {
                FlowSteps(steps: turn.steps, active: turn.done ? nil : turn.step)
            }
            if !turn.reply.isEmpty {
                Text(LocalizedStringKey(turn.reply)).font(Theme.font(14)).foregroundStyle(Theme.ink.opacity(0.94))
                    .lineSpacing(2.5).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else if !turn.done && turn.failed == nil && turn.confirm == nil {
                Thinking()
            }
            ForEach(turn.cards) { card in
                AnswerCardView(card: card, handlers: CardHandlers(ask: m.submit, timer: { s, l in m.startTimer(s, l) }))
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            }
            if let c = turn.confirm { ConfirmCard(confirm: c) { ok in m.answer(c.id, ok) } }
            if let f = turn.failed {
                Label(f, systemImage: "exclamationmark.triangle.fill").font(Theme.font(12)).foregroundStyle(Color.orange.opacity(0.9))
            }
        }
    }
}

struct FlowSteps: View {
    var steps: [String]
    var active: String?
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(steps.suffix(4).enumerated()), id: \.offset) { i, step in
                let live = step == active && i == min(steps.count, 4) - 1
                HStack(spacing: 5) {
                    if live { ProgressView().controlSize(.mini).tint(Theme.accent) }
                    else { Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.accent.opacity(0.85)) }
                    Text(step).font(Theme.font(11, .medium)).foregroundStyle(live ? Theme.ink : Theme.dim).lineLimit(1)
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(live ? Theme.accent.opacity(0.14) : Theme.faint))
            }
        }
    }
}

struct Thinking: View {
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(Theme.accent).frame(width: 6, height: 6)
                        .opacity(0.3 + 0.7 * max(0, sin(t * 5 - Double(i) * 0.8)))
                }
            }
        }
        .frame(height: 16)
    }
}

struct ConfirmCard: View {
    var confirm: NotchModel.Confirm
    var decide: (Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "hand.raised.fill").foregroundStyle(Theme.accent)
                Text("Shua wants to \(confirm.reason)").font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
            }
            if !confirm.detail.isEmpty {
                Text(confirm.detail).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.ink.opacity(0.8))
                    .lineLimit(5).textSelection(.enabled)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Don't") { decide(false) }.buttonStyle(PillStyle(primary: false)).keyboardShortcut(.cancelAction)
                Button { decide(true) } label: {
                    if Prefs.shared.touchToApprove { Label("Allow", systemImage: "touchid") } else { Text("Allow") }
                }
                .buttonStyle(PillStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1))
    }
}

struct PillStyle: ButtonStyle {
    var primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(12.5, .semibold))
            .foregroundStyle(primary ? Color.black : Theme.ink)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(Capsule().fill(primary ? AnyShapeStyle(Theme.glow) : AnyShapeStyle(Color.white.opacity(0.12))))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct InputBar: View {
    @ObservedObject var m: NotchModel
    @FocusState private var focused: Bool
    var body: some View {
        let busy: Bool = { if case .thinking = m.activity { return true } else { return false } }()
        HStack(spacing: 8) {
            Button { m.eye.toggle() } label: {
                Image(systemName: m.eye ? "eye.fill" : "eye.slash")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(m.eye ? Theme.accent : Theme.dim)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help(m.eye ? "Shua sees your screen with every question (click to stop)" : "Shua looks only when it needs to (click to always include your screen)")

            ZStack(alignment: .leading) {
                if m.activity == .listening {
                    Text(m.heard.isEmpty ? "Listening…" : m.heard)
                        .font(Theme.font(14)).foregroundStyle(m.heard.isEmpty ? Theme.dim : Theme.ink).lineLimit(1).truncationMode(.head)
                } else {
                    TextField("", text: $m.input, prompt: Text("Ask Shua anything, or hold ⌃⌥ to talk").foregroundStyle(Theme.dim))
                        .textFieldStyle(.plain)
                        .font(Theme.font(14))
                        .foregroundStyle(Theme.ink)
                        .focused($focused)
                        .onSubmit { send() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if busy || m.activity == .speaking {
                Button(action: m.stop) {
                    Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.ink)
                        .frame(width: 30, height: 30).background(Circle().fill(Color.white.opacity(0.14)))
                }.buttonStyle(.plain).help("Stop")
            }
            Button(action: m.talk) {
                ZStack {
                    Circle().fill(m.activity == .listening ? AnyShapeStyle(Theme.glow) : AnyShapeStyle(Color.white.opacity(0.12)))
                    if m.activity == .listening {
                        Circle().strokeBorder(Theme.accent.opacity(0.6), lineWidth: 2).scaleEffect(1 + CGFloat(m.level) * 0.45)
                    }
                    Image(systemName: m.activity == .listening ? "waveform" : "mic.fill")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(m.activity == .listening ? Color.black : Theme.ink)
                }
                .frame(width: 30, height: 30)
                .animation(.easeOut(duration: 0.08), value: m.level)
            }
            .buttonStyle(PressStyle()).help("Talk (or hold ⌃⌥)")
            if !m.input.trimmingCharacters(in: .whitespaces).isEmpty {
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 12.5, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 30, height: 30).background(Circle().fill(Theme.glow))
                }.buttonStyle(.plain).transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.leading, 6).padding(.trailing, 6).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(focused ? Theme.accent.opacity(0.35) : Theme.line, lineWidth: 1))
        .animation(Theme.spring, value: m.input.isEmpty)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true } }
        .onChange(of: m.mode) { _, mode in if mode == .open { focused = true } }
    }

    private func send() {
        let text = m.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        m.input = ""
        m.submit(text)
    }
}

/// Teaching Shua your look, in the notch: a ring fills while it watches each look, then a tick.
struct LookLessonCard: View {
    let lesson: NotchModel.LookLesson
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.12), lineWidth: 3)
                Circle().trim(from: 0, to: lesson.progress)
                    .stroke(Theme.glow, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: lesson.done ? "checkmark" : lesson.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(lesson.done ? AnyShapeStyle(Theme.glow) : AnyShapeStyle(Color.white))
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 44, height: 44)
            .animation(.linear(duration: 0.12), value: lesson.progress)
            VStack(alignment: .leading, spacing: 3) {
                Text(lesson.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .contentTransition(.opacity)
                Text(lesson.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 14)
        .padding(.horizontal, 6)
    }
}
