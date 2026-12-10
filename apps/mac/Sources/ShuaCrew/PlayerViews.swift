import AppKit
import SwiftUI

/// The music player, one design in two places: hanging from the notch, and on the lock screen.
/// Cover with the song's colour glowing behind it, a title that glides when it's too long, live bars, a scrubber, and a
/// controls row: favourite, back, play/pause, next, and where the sound is going.
struct PlayerCard: View {
    enum Place { case notch, lock }
    var p: NotchModel.Playing
    @ObservedObject var m: NotchModel
    var place: Place

    private var cover: CGFloat { place == .lock ? 76 : 64 }

    var body: some View {
        VStack(spacing: place == .lock ? 16 : 12) {
            HStack(spacing: 15) {
                Button(action: m.openPlayer) {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !p.playing)) { ctx in
                        let beat = p.playing ? MusicLevels.shared.pulse(ctx.date.timeIntervalSinceReferenceDate) : 0
                        CoverArt(image: p.art, size: cover, radius: cover * 0.22)
                            .shadow(color: p.tint.opacity(Prefs.shared.glowFromArtwork && place == .notch ? 0.4 + 0.35 * beat : 0), radius: 12 + 10 * beat, y: 4) // flat on the lock screen
                            .scaleEffect((p.playing ? 1 : 0.94) + beat * 0.025)
                    }
                    .animation(Theme.spring, value: p.playing)
                }
                .buttonStyle(PressStyle()).help("Open \(p.app)")
                VStack(alignment: .leading, spacing: 3) {
                    Marquee(text: p.title, font: Theme.font(place == .lock ? 17 : 16, .semibold), color: .white)
                    Marquee(text: p.artist, font: Theme.font(place == .lock ? 14 : 13.5, .medium), color: .white.opacity(0.58))
                }
                Bars(activity: .idle, level: 0, music: p.playing, tint: p.tint)
                    .opacity(p.playing ? 1 : 0.35)
            }
            Scrubber(p: p, seek: m.seek)
            HStack(spacing: 0) {
                if p.app == "Music" {
                    Control(symbol: m.loved ? "star.fill" : "star", size: 15, width: 40, tint: m.loved ? p.tint : .white.opacity(0.55), help: "Favourite") { m.media("love") }
                } else {
                    Control(symbol: "shuffle", size: 14, width: 40, tint: .white.opacity(0.55), help: "Shuffle") { m.media("shuffle") }
                }
                Spacer(minLength: 0)
                Control(symbol: "backward.fill", size: 21, width: 46, help: "Previous") { m.media("previous") }
                Spacer(minLength: 0)
                Control(symbol: p.playing ? "pause.fill" : "play.fill", size: 30, width: 54, tint: .white, help: p.playing ? "Pause" : "Play") { m.media("toggle") }
                Spacer(minLength: 0)
                Control(symbol: "forward.fill", size: 21, width: 46, help: "Next") { m.media("next") }
                Spacer(minLength: 0)
                if LyricsStore.enabled {
                    Control(symbol: m.showLyrics ? "quote.bubble.fill" : "quote.bubble", size: 15, width: 36, tint: m.showLyrics ? p.tint : .white.opacity(0.55), help: m.showLyrics ? "Hide lyrics" : "Lyrics") {
                        withAnimation(Theme.spring) { m.showLyrics.toggle() }
                    }
                }
                OutputButton(menu: place == .notch)
            }
            .padding(.horizontal, 4)
            if m.showLyrics && LyricsStore.enabled {
                LyricsView(p: p, seek: m.seek, size: place == .lock ? 23 : 20)
                    .frame(height: 200)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 16)).combined(with: .scale(scale: 0.98, anchor: .top)), removal: .opacity))
            }
        }
    }
}

/// Text that fits stays put; text that doesn't glides left, pauses, and comes round again, with soft edges.
struct Marquee: View {
    var text: String
    var font: Font
    var color: Color
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var moving = false
    private let gap: CGFloat = 36

    var body: some View {
        let overflow = textWidth > boxWidth + 1 && boxWidth > 0
        GeometryReader { box in
            HStack(spacing: gap) {
                label
                if overflow { label }
            }
            .offset(x: overflow && moving ? -(textWidth + gap) : 0)
            .animation(overflow && moving ? .linear(duration: Double(textWidth + gap) / 28).delay(1.6).repeatForever(autoreverses: false) : .none, value: moving)
            .onAppear { boxWidth = box.size.width; restart() }
            .onChange(of: box.size.width) { _, w in boxWidth = w }
        }
        .frame(height: lineHeight)
        .mask(LinearGradient(stops: overflow ? [.init(color: .clear, location: 0), .init(color: .black, location: 0.04), .init(color: .black, location: 0.92), .init(color: .clear, location: 1)] : [.init(color: .black, location: 0), .init(color: .black, location: 1)], startPoint: .leading, endPoint: .trailing))
        .clipped()
        .onChange(of: text) { _, _ in restart() }
        .help(text)
    }

    private var label: some View {
        Text(text).font(font).foregroundStyle(color).lineLimit(1).fixedSize()
            .background(GeometryReader { t in
                Color.clear
                    .onAppear { textWidth = t.size.width }
                    .onChange(of: t.size.width) { _, w in textWidth = w }
            })
    }

    private var lineHeight: CGFloat { 22 }

    private func restart() {
        moving = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { moving = true }
    }
}

/// Where the sound is going. In the notch it opens a menu of every output; on the lock screen (where menus can't show)
/// each tap moves to the next one. The icon is the device itself: laptop, AirPods, speaker, TV, AirPlay.
struct OutputButton: View {
    var menu: Bool
    @State private var devices: [AudioOutputs.Device] = []
    @State private var current: AudioOutputs.Device?
    @State private var hover = false

    var body: some View {
        Group {
            if menu {
                Menu {
                    ForEach(devices) { d in
                        Button { pick(d) } label: {
                            Label(d.name, systemImage: d.id == current?.id ? "checkmark" : d.symbol)
                        }
                    }
                } label: { icon }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            } else {
                Button { cycle() } label: { icon }.buttonStyle(PressStyle())
            }
        }
        .help(current.map { "Playing on \($0.name)" } ?? "Output")
        .onAppear(perform: reload)
        .onHover { hover = $0; if $0 { reload() } }
    }

    private var icon: some View {
        Image(systemName: current?.symbol ?? "speaker.wave.2")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white.opacity(hover ? 0.95 : 0.6))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 40, height: 34)
            .contentShape(Rectangle())
    }

    private func reload() {
        devices = AudioOutputs.all()
        current = AudioOutputs.current()
    }

    private func pick(_ d: AudioOutputs.Device) {
        if AudioOutputs.use(d) { withAnimation(Theme.snappy) { current = d } }
    }

    private func cycle() {
        reload()
        guard !devices.isEmpty else { return }
        let i = devices.firstIndex { $0.id == current?.id } ?? -1
        pick(devices[(i + 1) % devices.count])
    }
}
