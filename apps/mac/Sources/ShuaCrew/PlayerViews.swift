import AppKit
import ShuaCrewCore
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
                // Long audio (a podcast, a mix) skips by seconds; songs skip by track.
                if case .seconds(let back, _) = MediaSmart.skip(duration: p.duration) {
                    Control(symbol: "gobackward.15", size: 20, width: 46, help: "Back 15 seconds") { m.seek(MediaSmart.jump(from: p.elapsed(at: Date()), by: -back, duration: p.duration)) }
                } else {
                    Control(symbol: "backward.fill", size: 21, width: 46, help: "Previous") { m.media("previous") }
                }
                Spacer(minLength: 0)
                Control(symbol: p.playing ? "pause.fill" : "play.fill", size: 30, width: 54, tint: .white, help: p.playing ? "Pause" : "Play") { m.media("toggle") }
                Spacer(minLength: 0)
                if case .seconds(_, let forward) = MediaSmart.skip(duration: p.duration) {
                    Control(symbol: "goforward.30", size: 20, width: 46, help: "Forward 30 seconds") { m.seek(MediaSmart.jump(from: p.elapsed(at: Date()), by: forward, duration: p.duration)) }
                } else {
                    Control(symbol: "forward.fill", size: 21, width: 46, help: "Next") { m.media("next") }
                }
                Spacer(minLength: 0)
                if LyricsStore.enabled {
                    Control(symbol: m.showLyrics ? "quote.bubble.fill" : "quote.bubble", size: 15, width: 36, tint: m.showLyrics ? p.tint : .white.opacity(0.55), help: m.showLyrics ? "Hide lyrics" : "Lyrics") {
                        withAnimation(Theme.spring) { m.showLyrics.toggle() }
                    }
                }
                OutputButton(menu: place == .notch)
            }
            .padding(.horizontal, 4)
            if place == .notch { SmartRow(p: p, m: m) }
            if m.showLyrics && LyricsStore.enabled {
                LyricsView(p: p, seek: m.seek, size: place == .lock ? 23 : 20)
                    .frame(height: 200)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 16)).combined(with: .scale(scale: 0.98, anchor: .top)), removal: .opacity))
            }
        }
    }
}

/// The player's second row: shuffle, repeat, a sleep timer, more like this, and the Mac's volume.
struct SmartRow: View {
    var p: NotchModel.Playing
    @ObservedObject var m: NotchModel

    var body: some View {
        HStack(spacing: 2) {
            if p.app == "Music" || p.app == "Spotify" {
            Control(symbol: "shuffle", size: 12.5, width: 32, tint: m.shuffle ? p.tint : .white.opacity(0.5), help: m.shuffle ? "Shuffle is on" : "Shuffle") {
                withAnimation(Theme.snappy) { m.shuffle.toggle() }
                m.mediaDo(["command": "shuffle", "on": m.shuffle])
            }
            Control(symbol: MediaSmart.repeatSymbol(m.repeatMode), size: 12.5, width: 32, tint: m.repeatMode == "off" ? .white.opacity(0.5) : p.tint,
                    help: m.repeatMode == "off" ? "Repeat" : m.repeatMode == "one" ? "Repeating this song" : "Repeating all") {
                withAnimation(Theme.snappy) { m.repeatMode = MediaSmart.nextRepeat(m.repeatMode) }
                m.mediaDo(["command": "repeat", "mode": m.repeatMode])
            }
            }
            Menu {
                Button("Stop in 15 minutes") { m.setSleep(.minutes(15)) }
                Button("Stop in 30 minutes") { m.setSleep(.minutes(30)) }
                Button("Stop in an hour") { m.setSleep(.minutes(60)) }
                Button("Stop when this song ends") { m.setSleep(.endOfSong) }
                if m.sleepUntil != nil { Divider(); Button("Turn the sleep timer off") { m.setSleep(nil) } }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: m.sleepUntil == nil ? "moon.zzz" : "moon.zzz.fill").font(.system(size: 12.5, weight: .semibold))
                    if let until = m.sleepUntil {
                        TimelineView(.periodic(from: .now, by: 1)) { t in
                            Text(MediaSmart.left(until.timeIntervalSince(t.date))).font(Theme.font(10.5, .semibold)).monospacedDigit()
                        }
                    }
                }
                .foregroundStyle(m.sleepUntil == nil ? Color.white.opacity(0.5) : p.tint)
                .frame(minWidth: 32, minHeight: 28).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(m.sleepUntil == nil ? "Sleep timer" : "The music stops by itself")
            if p.app == "Music" {
                Control(symbol: "sparkles", size: 12.5, width: 32, tint: .white.opacity(0.5), help: "Play more like this") { m.mediaDo(["command": "play_similar"]) }
            }
            Spacer(minLength: 10)
            Image(systemName: m.volume < 1 ? "speaker.slash.fill" : m.volume < 40 ? "speaker.wave.1.fill" : "speaker.wave.2.fill")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.5)).frame(width: 18)
                .contentTransition(.symbolEffect(.replace))
            GlassSlider(value: Binding(get: { m.volume }, set: { m.setVolume($0) }), in: 0...100).frame(width: 118)
                .help("The Mac's volume")
        }
        .padding(.horizontal, 4)
        .frame(height: 28)
        .onAppear { m.readPlayerModes() }
        .onChange(of: p.app) { _, _ in m.readPlayerModes() }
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


/// The music peek, laid out like the Dynamic Island's expanded player: the cover starts up in the black band beside
/// the camera (left ear), the live wave sits in the right ear, the title just under the band, then one scrubber and
/// one transport row. Everything else (favourite, shuffle, repeat, sleep, volume, lyrics) folds behind More.
struct IslandPlayer: View {
    var p: NotchModel.Playing
    @ObservedObject var m: NotchModel
    /// The black band's height (the hardware notch).
    var band: CGFloat
    static let art: CGFloat = 52
    /// The whole peek's height, from the top of the panel: the player starts 10 pt down (inside the band), its top
    /// row is the cover or the title block under the band, whichever is taller, then the scrubber (14), the
    /// transport (38) and the card's bottom padding (14), plus a little air so nothing ever touches the edge.
    static func height(band: CGFloat, more: Bool, lyrics: Bool) -> CGFloat {
        let top = max(art, (band - 10) + 17 + 15 + 4)
        return 10 + top + 8 + 14 + 38 + 14 + 4 + (more ? 36 : 0) + (lyrics ? 190 : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Button(action: m.openPlayer) {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !p.playing)) { ctx in
                        let beat = p.playing ? MusicLevels.shared.pulse(ctx.date.timeIntervalSinceReferenceDate) : 0
                        CoverArt(image: p.art, size: Self.art, radius: 13)
                            .shadow(color: p.tint.opacity(0.35 + 0.3 * beat), radius: 10 + 5 * beat, y: 4)
                            .scaleEffect(p.playing ? 1 : 0.93)
                    }
                    .animation(Theme.spring, value: p.playing)
                }
                .buttonStyle(PressStyle()).help("Open \(p.app)")
                VStack(alignment: .leading, spacing: 2) {
                    Color.clear.frame(height: max(0, band - 10))
                    Marquee(text: p.title, font: Theme.font(14, .semibold), color: .white)
                    Marquee(text: p.artist, font: Theme.font(12, .medium), color: .white.opacity(0.6))
                }
                HStack(spacing: 10) {
                    Bars(activity: .idle, level: 0, music: p.playing, tint: p.tint)
                        .opacity(p.playing ? 1 : 0.35)
                    // The way into chat from the player (the idle peek has its own "Ask Shua anything").
                    Button(action: { Prefs.shared.notchChat ? m.open() : m.openChat() }) {
                        Image(systemName: "bubble.left.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                            .frame(width: 26, height: 26).glassCircle(interactive: true)
                    }
                    .buttonStyle(PressStyle()).help("Chat with Shua (⌥Space)")
                }
                .padding(.top, max(0, band / 2 - 16))
            }
            Scrubber(p: p, seek: m.seek).padding(.top, 8)
            HStack(spacing: 0) {
                Control(symbol: m.playerMore ? "ellipsis.circle.fill" : "ellipsis.circle", size: 15, width: 34, tint: m.playerMore ? p.tint : .white.opacity(0.55), help: "More") {
                    withAnimation(Theme.spring) { m.playerMore.toggle() }
                }
                Spacer(minLength: 0)
                if case .seconds(let back, _) = MediaSmart.skip(duration: p.duration) {
                    Control(symbol: "gobackward.15", size: 17, width: 46, help: "Back 15 seconds") { m.seek(MediaSmart.jump(from: p.elapsed(at: Date()), by: -back, duration: p.duration)) }
                } else {
                    Control(symbol: "backward.fill", size: 17, width: 46, help: "Previous") { m.media("previous") }
                }
                Control(symbol: p.playing ? "pause.fill" : "play.fill", size: 25, width: 54, tint: .white, help: p.playing ? "Pause" : "Play") { m.media("toggle") }
                if case .seconds(_, let forward) = MediaSmart.skip(duration: p.duration) {
                    Control(symbol: "goforward.30", size: 17, width: 46, help: "Forward 30 seconds") { m.seek(MediaSmart.jump(from: p.elapsed(at: Date()), by: forward, duration: p.duration)) }
                } else {
                    Control(symbol: "forward.fill", size: 17, width: 46, help: "Next") { m.media("next") }
                }
                Spacer(minLength: 0)
                OutputButton(menu: true).frame(width: 34)
            }
            .frame(height: 38)
            if m.playerMore {
                HStack(spacing: 4) {
                    if LyricsStore.enabled {
                        Control(symbol: m.showLyrics ? "quote.bubble.fill" : "quote.bubble", size: 14, width: 34, tint: m.showLyrics ? p.tint : .white.opacity(0.55), help: m.showLyrics ? "Hide lyrics" : "Lyrics") {
                            withAnimation(Theme.spring) { m.showLyrics.toggle() }
                        }
                    }
                    SmartRow(p: p, m: m)
                }
                .frame(height: 36)
                .transition(.opacity.combined(with: .offset(y: -6)))
            }
            if m.showLyrics && LyricsStore.enabled {
                LyricsView(p: p, seek: m.seek, size: 18)
                    .frame(height: 180).padding(.top, 10)
                    .transition(.opacity.combined(with: .offset(y: 12)))
            }
        }
    }
}

/// A peek Shua opened by itself, with music on: the cover in the left ear, the wave in the right (drawn by the
/// header), and here one centred line, title then artist, over a hairline of progress.
struct IslandMini: View {
    var p: NotchModel.Playing
    static let height: CGFloat = 34

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(p.title).font(Theme.font(13, .semibold)).foregroundStyle(.white)
                Text(p.artist).font(Theme.font(13, .medium)).foregroundStyle(.white.opacity(0.55))
            }
            .lineLimit(1).truncationMode(.tail)
            .frame(maxWidth: .infinity)
            if p.duration > 0 {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    GeometryReader { g in
                        let done = min(1, max(0, p.elapsed(at: ctx.date) / p.duration))
                        Capsule().fill(.white.opacity(0.12))
                            .overlay(alignment: .leading) { Capsule().fill(p.tint).frame(width: g.size.width * done) }
                    }
                    .frame(height: 2)
                }
                .padding(.horizontal, 6)
            }
        }
    }
}
