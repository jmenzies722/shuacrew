import AppKit
import ShuaCrewCore
import SwiftUI

/// Your voice as a wave: the mic level is sampled at a steady 40 Hz (however often the mic reports), eased so it
/// never jitters, and drawn newest-in-the-middle so the sound seems to spread out from the centre.
@MainActor
final class VoiceWave {
    static let shared = VoiceWave()
    private(set) var samples = [Float](repeating: 0, count: 48)
    private var target: Float = 0
    private var eased: Float = 0
    private var last = 0.0
    private var gain = WaveGain()
    /// The loudest thing heard since the last reset (raw), for the log: tells a dead mic from a quiet one.
    private(set) var loudest: Float = 0

    /// A new mic level (raw, RMS-based): evened out so a quiet mic moves the wave as much as a loud one.
    func push(_ level: Float) { loudest = max(loudest, level); target = gain.apply(level) }

    func reset() { samples = samples.map { _ in 0 }; target = 0; eased = 0; gain = WaveGain(); loudest = 0 }

    /// Advance to `now`: one sample per 25 ms, each eased toward the latest level (quick up, slower down).
    func tick(_ now: Double) {
        if last == 0 || now - last > 0.5 { last = now; return }
        while now - last >= 0.025 {
            last += 0.025
            eased += (target - eased) * (target > eased ? 0.55 : 0.18)
            samples.removeFirst()
            samples.append(eased)
        }
    }
}

struct VoiceWaveView: View {
    var tint: Color = Theme.accent
    var active = true
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !active)) { ctx in
            let now = ctx.date.timeIntervalSinceReferenceDate
            Canvas { g, size in
                let wave = VoiceWave.shared
                wave.tick(now)
                let s = wave.samples
                let n = s.count
                let bar: CGFloat = 2.6, gap: CGFloat = 2.2
                let count = Int(size.width / (bar + gap)) | 1 // odd, so one bar sits in the middle
                let mid = count / 2
                for i in 0..<count {
                    let d = abs(i - mid)
                    let sample = CGFloat(s[max(0, n - 1 - d * n / max(mid, 1) / 2)])
                    // A resting shimmer so it's alive before you speak, then your voice on top of it.
                    let idle = 0.12 + 0.08 * sin(now * 3.1 - Double(d) * 0.45)
                    let fall = 1 - CGFloat(d) / CGFloat(mid + 1) * 0.55
                    let h = max(2.2, size.height * min(1, (CGFloat(idle) + sample * 1.1) * fall))
                    let x = CGFloat(i) * (bar + gap) + (size.width - CGFloat(count) * (bar + gap) + gap) / 2
                    let rect = CGRect(x: x, y: (size.height - h) / 2, width: bar, height: h)
                    let edge = 1 - Double(d) / Double(mid + 1)
                    g.fill(Path(roundedRect: rect, cornerRadius: bar / 2), with: .color(tint.opacity(0.35 + 0.65 * edge)))
                }
            }
        }
    }
}

/// Live words: each new or changed word fades up (and the newest glows in the accent for a moment), the way the text
/// settles in a good dictation app. Only the tail is shown, so the latest words are always in view.
struct LiveTranscript: View {
    var text: String
    var placeholder: String
    var size: CGFloat = 15
    var lines = 2
    var maxChars = 96
    @StateObject private var words = Words()

    var body: some View {
        Group {
            if text.isEmpty {
                TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                    Text(placeholder).font(Theme.font(size, .medium))
                        .foregroundStyle(Theme.dim.opacity(0.65 + 0.35 * sin(ctx.date.timeIntervalSinceReferenceDate * 2.4)))
                }
            } else {
                TimelineView(.animation(minimumInterval: 1 / 60, paused: words.settled)) { ctx in
                    // A paused timeline can hand back a stale date: never render older than the real clock.
                    Text(words.render(now: max(ctx.date, Date()).timeIntervalSinceReferenceDate))
                        .font(Theme.font(size, .medium))
                        .lineLimit(lines)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { words.update(Self.tail(text, maxChars)) }
        .onChange(of: text) { _, t in words.update(Self.tail(t, maxChars)) }
    }

    /// The last `limit` characters, cut at a word, with an ellipsis if anything was dropped.
    static func tail(_ s: String, _ limit: Int) -> String {
        guard s.count > limit else { return s }
        let cut = s.suffix(limit)
        if let space = cut.firstIndex(of: " ") { return "…" + cut[cut.index(after: space)...] }
        return "…" + cut
    }

    @MainActor
    final class Words: ObservableObject {
        private var list: [String] = []
        private var born: [Double] = []
        @Published var settled = true
        private static let fade = 0.28, glow = 0.7

        func update(_ text: String) {
            let next = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            let now = Date.timeIntervalSinceReferenceDate
            var stamps: [Double] = []
            for (i, w) in next.enumerated() {
                // A word the recognizer kept keeps its age; a new or corrected one starts fresh.
                stamps.append(i < list.count && list[i] == w ? born[i] : (i < list.count && list[i].lowercased().hasPrefix(w.lowercased().prefix(2)) ? born[i] : now))
            }
            list = next; born = stamps
            settled = false
        }

        func render(now: Double) -> AttributedString {
            var out = AttributedString()
            var newest = 0.0
            for (i, w) in list.enumerated() {
                let age = now - born[i]
                newest = max(newest, born[i])
                var piece = AttributedString((i == 0 ? "" : " ") + w)
                let fadeIn = min(1, max(0, age / Self.fade))
                let accent = max(0, 1 - age / Self.glow)
                piece.foregroundColor = Color(nsColor: NSColor(Theme.ink).blended(withFraction: accent * 0.55, of: NSColor(Theme.accent)) ?? .white).opacity(0.25 + 0.75 * fadeIn)
                out += piece
            }
            if now - newest > Self.glow { DispatchQueue.main.async { self.settled = true } }
            return out
        }
    }
}

/// The listening island: what you're saying as you say it, your voice as a wave underneath, and what letting go will
/// do. Dictating, it names the app the words are going into; afterwards it confirms they landed.
struct ListeningCard: View {
    @ObservedObject var m: NotchModel

    var body: some View {
        let d = m.dictating
        VStack(alignment: .leading, spacing: 9) {
            if d?.phase == .pasted {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.green)
                        .symbolEffect(.bounce, value: d?.phase)
                    Text(m.heard.isEmpty ? "Nothing heard" : "Typed into \(d?.app ?? "your app")").font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
            } else {
                LiveTranscript(text: m.heard, placeholder: d.map { "Speak, and it types into \($0.app)" } ?? "Listening…")
                    .overlay {
                        if d?.phase == .refining { Shimmer().allowsHitTesting(false) }
                    }
            }
            HStack(spacing: 10) {
                VoiceWaveView(tint: d?.phase == .pasted ? Color.green : Theme.accent, active: m.activity == .listening || d?.phase == .refining)
                    .frame(height: 16)
                    .scaleEffect(y: d?.phase == .pasted ? 0.25 : 1) // the wave settles flat once the words are in
                Text(hint).font(Theme.font(11, .medium)).foregroundStyle(Theme.dim).lineLimit(1).fixedSize()
                    .contentTransition(.opacity)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 12)
        .animation(Theme.snappy, value: m.dictating)
        .animation(.easeOut(duration: 0.2), value: m.heard.count > 46)
    }

    private var hint: String {
        if let d = m.dictating {
            switch d.phase {
            case .listening: return "Let go of ⌥ to type it"
            case .refining: return "Polishing…"
            case .pasted: return "Done"
            }
        }
        return m.holdingKeys ? "Let go to ask" : "Pause when you're done"
    }
}

/// A soft light sweeping over text while Whisper polishes the words.
struct Shimmer: View {
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.1) / 1.1
            GeometryReader { g in
                LinearGradient(colors: [.clear, Theme.accent.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: g.size.width * 0.35)
                    .offset(x: -g.size.width * 0.35 + (g.size.width * 1.35) * t)
                    .blendMode(.plusLighter)
            }
        }
    }
}

/// How long you've been talking, beside the camera.
struct ListenClock: View {
    var since: Date
    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { ctx in
            Text(Theme.clock(ctx.date.timeIntervalSince(since))).font(Theme.font(11.5, .semibold)).monospacedDigit().foregroundStyle(Theme.dim)
        }
    }
}

/// Opening the lid: the time big, the date, the battery and your next meeting, for a few seconds.
struct WakeGlance: View {
    @State private var next: (title: String, when: Date)? = NextEvent.read()
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(ctx.date, format: .dateTime.hour().minute()).font(Theme.font(30, .semibold)).foregroundStyle(Theme.ink).monospacedDigit()
                    Text(ctx.date, format: .dateTime.weekday(.wide).month(.wide).day()).font(Theme.font(12, .medium)).foregroundStyle(Theme.dim)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 6) {
                    if let b = Battery.read() {
                        HStack(spacing: 5) {
                            Text("\(b.percent)%").font(Theme.font(13, .semibold)).monospacedDigit()
                            Image(systemName: b.charging ? "battery.100percent.bolt" : b.percent > 60 ? "battery.75percent" : b.percent > 25 ? "battery.50percent" : "battery.25percent")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(b.charging ? Color.green : b.percent <= 20 ? Color.orange : Theme.ink)
                        }
                        .foregroundStyle(Theme.ink)
                    }
                    if let n = next, n.when > ctx.date {
                        Label("\(n.title) · \(n.when.formatted(date: .omitted, time: .shortened))", systemImage: "calendar")
                            .font(Theme.font(12, .medium)).foregroundStyle(Theme.accent).lineLimit(1)
                    } else {
                        Label("Nothing else today", systemImage: "calendar").font(Theme.font(12, .medium)).foregroundStyle(Theme.dim)
                    }
                }
            }
        }
        .padding(.top, 8)
    }
}

/// The morning brief as a sheet that slides out of the notch: Shua's card, plus a way to ask more or put it away.
struct BriefSheet: View {
    @ObservedObject var m: NotchModel
    var card: AnswerCard
    var body: some View {
        VStack(spacing: 10) {
            AnswerCardView(card: card, handlers: CardHandlers(ask: { q in m.dismissBrief(); m.submit(q) }, timer: { s, l in m.startTimer(s, l) }))
            HStack(spacing: 8) {
                // The same sheet shows "Try saying", which isn't about your day.
                if card.title != "Try saying" { Chip(symbol: "bubble.left.fill", text: "Ask about my day") { m.dismissBrief(); m.submit("Tell me more about my day: what should I do first?") } }
                Spacer(minLength: 0)
                Button { m.dismissBrief() } label: {
                    Text("Done").font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 14).frame(height: 28).glassCapsule(interactive: true)
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(.top, 4)
    }
}
