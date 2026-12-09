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
                .overlay(Capsule().strokeBorder(Theme.amber.opacity(activity == .idle ? 0.18 : 0.55), lineWidth: 0.8))
                .shadow(color: Theme.ember.opacity(activity == .idle ? 0 : 0.55), radius: activity == .idle ? 0 : 6)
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
            .shadow(color: Theme.amber.opacity(0.9), radius: 3)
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
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: activity == .idle && !music)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(0..<5, id: \.self) { i in
                    Capsule()
                        .fill(activity == .idle ? AnyShapeStyle(Color.white.opacity(0.75)) : AnyShapeStyle(Theme.glow))
                        .frame(width: 3, height: height(i, t))
                }
            }
            .frame(height: 16)
        }
    }
    private func height(_ i: Int, _ t: Double) -> CGFloat {
        let phase = Double(i) * 0.9
        switch activity {
        case .listening: return 3 + CGFloat(level) * 13 * CGFloat(0.55 + 0.45 * abs(sin(t * 9 + phase)))
        case .speaking: return 4 + 10 * CGFloat(abs(sin(t * 6.5 + phase)))
        case .thinking: return 3 + 9 * CGFloat(max(0, sin(t * 5 - Double(i) * 0.7)))
        case .idle: return music ? 3 + 9 * CGFloat(abs(sin(t * 3.2 + phase * 1.3))) : 3
        }
    }
}

struct NotchView: View {
    @ObservedObject var m: NotchModel

    var body: some View {
        let size = m.size
        ZStack(alignment: .top) {
            NotchShape(top: m.mode == .rest ? 6 : 12, bottom: m.bottomRadius)
                .fill(Color.black)
                .shadow(color: .black.opacity(m.mode == .rest ? 0 : 0.55), radius: 22, y: 10)
            VStack(spacing: 0) {
                header
                    .frame(height: m.notch.height)
                if m.mode == .peek { PeekCard(m: m).transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top))) }
                if m.mode == .open { OpenPanel(m: m).transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top))) }
            }
            .padding(.horizontal, m.mode == .rest ? 6 : 12 + 14)
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(NotchShape(top: m.mode == .rest ? 6 : 12, bottom: m.bottomRadius))
        }
        .frame(width: size.width, height: size.height)
        .animation(Theme.spring, value: m.mode)
        .animation(Theme.spring, value: m.live)
        .animation(Theme.spring, value: m.turns.isEmpty)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    /// The row level with the camera housing: Shua on the left, what it's doing on the right, nothing in the middle.
    private var header: some View {
        HStack(spacing: 8) {
            if m.mode != .rest || m.live {
                ShuaFace(activity: m.activity, level: m.level, size: m.mode == .rest ? 17 : 19)
                    .transition(.opacity.combined(with: .scale))
                if m.mode == .open {
                    Text(m.statusLine).font(Theme.font(12, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                        .transition(.opacity)
                }
            }
            Spacer(minLength: m.notch.width + 8)
            if m.mode == .open {
                HStack(spacing: 4) {
                    IconButton(symbol: m.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", help: m.muted ? "Unmute Shua" : "Mute Shua") { m.muted.toggle() }
                    IconButton(symbol: "square.and.pencil", help: "New conversation") { m.newChat() }
                    IconButton(symbol: "xmark", help: "Close (Esc)") { m.close() }
                }
                .transition(.opacity)
            } else if m.mode != .rest || m.live {
                Bars(activity: m.activity, level: m.level, music: m.playing?.playing == true)
                    .padding(.trailing, 2)
                    .transition(.opacity.combined(with: .scale))
            }
        }
        .padding(.top, 1)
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

// MARK: - Peek: what's playing, or the time, and a way in

struct PeekCard: View {
    @ObservedObject var m: NotchModel
    var body: some View {
        HStack(spacing: 14) {
            if let p = m.playing {
                art(p)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.title).font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(p.artist).font(Theme.font(12)).foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    MediaButton(symbol: "backward.fill") { m.media("previous") }
                    MediaButton(symbol: p.playing ? "pause.fill" : "play.fill", big: true) { m.media("toggle") }
                    MediaButton(symbol: "forward.fill") { m.media("next") }
                }
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ctx.date, format: .dateTime.hour().minute()).font(Theme.font(26, .semibold)).foregroundStyle(Theme.ink).monospacedDigit()
                        Text(ctx.date, format: .dateTime.weekday(.wide).month(.wide).day()).font(Theme.font(12)).foregroundStyle(Theme.dim)
                    }
                }
                Spacer(minLength: 4)
            }
            Divider().frame(height: 40).overlay(Theme.line)
            VStack(spacing: 6) {
                Button(action: m.talk) {
                    Image(systemName: "waveform").font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                        .frame(width: 38, height: 38).background(Circle().fill(Theme.glow))
                }.buttonStyle(.plain).help("Talk to Shua (⌃⌥Space)")
                Button(action: m.open) {
                    Text("Type ⌥␣").font(Theme.font(10, .medium)).foregroundStyle(Theme.dim)
                }.buttonStyle(.plain)
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private func art(_ p: NotchModel.Playing) -> some View {
        Group {
            if let image = p.art { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else { ZStack { Theme.faint; Image(systemName: "music.note").foregroundStyle(Theme.dim) } }
        }
        .frame(width: 56, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
    }
}

struct MediaButton: View {
    var symbol: String
    var big = false
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: big ? 19 : 14, weight: .semibold))
                .foregroundStyle(Theme.ink.opacity(hover ? 1 : 0.85))
                .frame(width: big ? 38 : 30, height: 34)
                .background(Circle().fill(hover ? Theme.faint : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - Open: the conversation and the input

struct OpenPanel: View {
    @ObservedObject var m: NotchModel
    var body: some View {
        VStack(spacing: 10) {
            if m.turns.isEmpty { Suggestions(m: m) } else { Conversation(m: m) }
            InputBar(m: m)
        }
        .padding(.top, 8)
        .padding(.bottom, 14)
    }
}

struct Suggestions: View {
    @ObservedObject var m: NotchModel
    private let ideas: [(String, String)] = [
        ("eye", "What's on my screen?"), ("music.note", "Play something to focus to"),
        ("folder", "Tidy my Downloads folder"), ("calendar", "What's on my calendar today?"),
        ("doc.text.magnifyingglass", "Summarize this page"), ("moon", "Turn on dark mode"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hey. What can I do on your Mac?").font(Theme.font(17, .semibold)).foregroundStyle(Theme.ink)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(ideas, id: \.1) { idea in
                    Chip(symbol: idea.0, text: idea.1) { m.submit(idea.1) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct Chip: View {
    var symbol: String
    var text: String
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.amber)
                Text(text).font(Theme.font(12, .medium)).foregroundStyle(Theme.ink.opacity(0.9)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(hover ? Color.white.opacity(0.12) : Theme.faint))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct Conversation: View {
    @ObservedObject var m: NotchModel
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(m.turns) { turn in TurnView(turn: turn, m: m).id(turn.id) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.vertical, 4)
            }
            .onChange(of: m.turns.last?.reply) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: m.turns.count) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: m.turns.last?.confirm) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom))
    }
}

struct TurnView: View {
    var turn: NotchModel.Turn
    @ObservedObject var m: NotchModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer(minLength: 60)
                HStack(spacing: 6) {
                    if turn.spoken { Image(systemName: "waveform").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.amber) }
                    if turn.looked { Image(systemName: "eye.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.amber) }
                    Text(turn.asked).font(Theme.font(13, .medium)).foregroundStyle(Theme.ink).textSelection(.enabled)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.11)))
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
                    if live { ProgressView().controlSize(.mini).tint(Theme.amber) }
                    else { Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.amber.opacity(0.85)) }
                    Text(step).font(Theme.font(11, .medium)).foregroundStyle(live ? Theme.ink : Theme.dim).lineLimit(1)
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(live ? Theme.amber.opacity(0.14) : Theme.faint))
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
                    Circle().fill(Theme.amber).frame(width: 6, height: 6)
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
                Image(systemName: "hand.raised.fill").foregroundStyle(Theme.amber)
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
                Button("Allow") { decide(true) }.buttonStyle(PillStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.amber.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.amber.opacity(0.45), lineWidth: 1))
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
                    .foregroundStyle(m.eye ? Theme.amber : Theme.dim)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help(m.eye ? "Shua sees your screen with every question (click to stop)" : "Shua looks only when it needs to (click to always include your screen)")

            ZStack(alignment: .leading) {
                if m.activity == .listening {
                    Text(m.heard.isEmpty ? "Listening…" : m.heard)
                        .font(Theme.font(14)).foregroundStyle(m.heard.isEmpty ? Theme.dim : Theme.ink).lineLimit(1).truncationMode(.head)
                } else {
                    TextField("", text: $m.input, prompt: Text("Ask Shua, or tell it what to do…").foregroundStyle(Theme.dim))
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
                        Circle().strokeBorder(Theme.amber.opacity(0.6), lineWidth: 2).scaleEffect(1 + CGFloat(m.level) * 0.45)
                    }
                    Image(systemName: m.activity == .listening ? "waveform" : "mic.fill")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(m.activity == .listening ? Color.black : Theme.ink)
                }
                .frame(width: 30, height: 30)
                .animation(.easeOut(duration: 0.08), value: m.level)
            }
            .buttonStyle(.plain).help("Talk (⌃⌥Space)")
            if !m.input.trimmingCharacters(in: .whitespaces).isEmpty {
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 12.5, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 30, height: 30).background(Circle().fill(Theme.glow))
                }.buttonStyle(.plain).transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.leading, 6).padding(.trailing, 6).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(focused ? Theme.amber.opacity(0.35) : Theme.line, lineWidth: 1))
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
