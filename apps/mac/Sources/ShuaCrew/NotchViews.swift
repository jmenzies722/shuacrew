import AppKit
import ShuaCrewCore
import SwiftUI

/// Shua's face: a dark visor with two amber eyes. They blink now and then, glance side to side while Shua works,
/// open with your voice while it listens, and pulse while it speaks.
struct ShuaFace: View {
    var activity: NotchModel.Activity
    var level: Float
    var size: CGFloat = 22
    /// How the eyes feel (the notch passes Shua's mood; everywhere else they're calm).
    var mood: Mood = .calm
    /// Where Shua's hands are working, -1 (far left of the screen) to 1: the eyes glance that way.
    var lookX: CGFloat = 0
    @State private var blink = false
    @State private var glance: CGFloat = 0
    @State private var pulse = false
    @State private var pace = BlinkPace()

    /// The blink loop outlives any one render, so it reads the mood's pace from here.
    private final class BlinkPace { var every: ClosedRange<Double> = 2.5...5.5; var hold = 0.12 }

    var body: some View {
        let listening = activity == .listening, speaking = activity == .speaking
        let thinking: Bool = { if case .thinking = activity { return true } else { return false } }()
        // Your voice and Shua's own always win: a mood only shapes the eyes when they'd otherwise sit still.
        let look = listening || speaking ? Mood.calm.eyes : mood.eyes
        let open = (listening ? 1 + CGFloat(level) * 0.9 : speaking ? (level > 0.01 ? 0.8 + CGFloat(level) * 0.8 : (pulse ? 1.25 : 0.85)) : 1) * CGFloat(look.open)
        ZStack {
            Capsule()
                .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
                .overlay(Capsule().strokeBorder(Theme.accent.opacity(activity == .idle ? 0.18 : 0.55), lineWidth: 0.8))
                .shadow(color: Theme.deep.opacity(activity == .idle ? 0 : 0.55), radius: activity == .idle ? 0 : 6)
            HStack(spacing: size * 0.2) {
                eye(open, smile: look.smile.left, tilt: look.tilt)
                eye(open, smile: look.smile.right, tilt: -look.tilt)
            }
            .offset(x: (lookX != 0 ? max(-1, min(1, lookX)) * 1.3 : glance) * size * 0.12, y: CGFloat(look.drop) * size)
            .animation(.spring(response: 0.34, dampingFraction: 0.62), value: mood)
            .animation(.easeInOut(duration: 0.3), value: lookX)
        }
        .frame(width: size * 1.45, height: size * 0.82)
        .onAppear { pace.every = mood.eyes.blinkEvery; pace.hold = mood.eyes.blinkFor; scheduleBlink() }
        .onChange(of: mood) { _, m in pace.every = m.eyes.blinkEvery; pace.hold = m.eyes.blinkFor }
        .onChange(of: thinking) { _, on in
            if on { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { glance = 1 } }
            else { withAnimation(.easeOut(duration: 0.2)) { glance = 0 } }
        }
        .onChange(of: speaking) { _, on in
            if on { withAnimation(.easeInOut(duration: 0.32).repeatForever(autoreverses: true)) { pulse = true } }
            else { withAnimation(.easeOut(duration: 0.2)) { pulse = false } }
        }
    }

    @ViewBuilder private func eye(_ open: CGFloat, smile: Bool, tilt: Double) -> some View {
        if smile {
            // A smiling eye: a small arc, like ^.
            Circle().trim(from: 0.56, to: 0.94)
                .stroke(Theme.glow, style: StrokeStyle(lineWidth: size * 0.085, lineCap: .round))
                .frame(width: size * 0.25, height: size * 0.25)
                .offset(y: size * 0.07)
                .frame(width: size * 0.22, height: size * 0.26)
                .shadow(color: Theme.accent.opacity(0.9), radius: 3)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        } else {
            Capsule()
                .fill(Theme.glow)
                .frame(width: size * 0.22, height: blink ? size * 0.04 : size * 0.26 * open)
                .rotationEffect(.degrees(tilt))
                .shadow(color: Theme.accent.opacity(0.9), radius: 3)
                .animation(.easeOut(duration: 0.09), value: blink)
                .animation(.easeOut(duration: 0.08), value: open)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        }
    }

    private func scheduleBlink() {
        let pace = pace
        DispatchQueue.main.asyncAfter(deadline: .now() + .random(in: pace.every)) {
            blink = true
            DispatchQueue.main.asyncAfter(deadline: .now() + pace.hold) { blink = false; scheduleBlink() }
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
        // Speaking: the bars follow Shua's real voice, with a gentle wave so they never sit perfectly still.
        case .speaking: return 3 + 3 * CGFloat(Self.flow(i, t, speed: 3.4)) + 10 * CGFloat(level) * CGFloat(0.6 + 0.4 * Self.flow(i, t, speed: 5.1))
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

    /// With the orb on, the notch draws nothing (owner, 2026-12-15: its blue edge never lined up with the real notch,
    /// and the orb and its caption already show listening and talking). It still takes a click, which opens the orb's
    /// chat. On the lock screen it's the notch as before, since the orb isn't there.
    var body: some View {
        if OrbHome.enabled && !m.locked {
            Color.clear.frame(width: m.size.width, height: m.size.height).contentShape(Rectangle())
        } else {
            island
        }
    }

    @ViewBuilder private var island: some View {
        let size = m.size
        // Open, the sides fall straight from the top of the screen (no outward flare), like one piece of glass growing out of the notch.
        let shape = NotchShape(top: m.mode == .rest ? 6 : 0, bottom: m.bottomRadius)
        ZStack(alignment: .top) {
            if musicEars, let p = m.playing {
                // The beat, glowing out from under the notch in the song's colour.
                TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                    let beat = MusicLevels.shared.pulse(ctx.date.timeIntervalSinceReferenceDate)
                    shape.fill(p.tint)
                        .frame(width: size.width, height: size.height)
                        .blur(radius: 5 + 4 * beat)
                        .opacity(0.08 + 0.16 * beat)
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
            // Shua at work: colours flow round the edge, the way Apple Intelligence lights the screen.
            if m.activity != .idle && !m.locked {
                AIGlow(shape: shape, intensity: 1, level: CGFloat(m.level), width: m.mode == .rest ? 1.6 : 2)
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
            NotchBody(open: m.mode != .rest, solidTop: m.notch.height / max(size.height, 1), look: prefs.notchLook, shape: shape)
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
                .overlay {
                    // Song-coloured edge: the cover's colour traces the notch's outline and pulses with the beat.
                    if prefs.glowFromArtwork, m.activity == .idle, let p = m.playing, p.playing, m.mode != .listen {
                        // The line and its glow are each drawn once; the beat only changes how bright they are. (A line whose
                        // width and shadow follow the beat is repainted by the processor 30 times a second, all day.)
                        let line = LinearGradient(colors: [p.tint.opacity(0.15), p.tint, p.tint.opacity(0.15)], startPoint: .leading, endPoint: .trailing)
                            .mask(shape.stroke(lineWidth: m.mode == .rest ? 1.5 : 1.2))
                        TimelineView(.animation(minimumInterval: 1 / 30, paused: m.mode != .rest)) { ctx in
                            let beat = m.mode == .rest ? MusicLevels.shared.pulse(ctx.date.timeIntervalSinceReferenceDate) : 0
                            ZStack {
                                line.opacity(m.mode == .rest ? 0.35 + 0.6 * beat : 0.55)
                                if m.mode == .rest { line.blur(radius: 3).opacity(0.7 * beat) }
                            }
                        }
                        // The light lives on the lower edge only: it fades out on the way up, so the notch still
                        // reads as one black piece hanging from the top of the screen, never an outlined box.
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: m.mode == .rest ? 0.45 : 0.12), .init(color: .black, location: m.mode == .rest ? 0.95 : 0.4)],
                                             startPoint: .top, endPoint: .bottom).padding(-12))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }
                }
                .overlay(alignment: .top) {
                    // One piece with the hardware notch: the band beside it is true black (no tint, no edge light),
                    // then melts into the glass below, so there's no seam where the screen's notch ends.
                    let solid: CGFloat = m.mode == .rest ? 2 : m.notch.height
                    let fade: CGFloat = m.mode == .rest ? 3 : 30
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: solid / (solid + fade)), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: solid + fade)
                        // Clipped to the whole notch (not this strip), so the black melts downward with no lip of its own.
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .clipShape(shape)
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(m.mode == .rest || !prefs.notchShadow ? 0 : 0.45), radius: 24, y: 10) // one soft neutral shadow
            VStack(spacing: 0) {
                header
                    .frame(height: m.notch.height)
                if m.mode == .rest && (m.dropHover || m.swallowing) {
                    DropZone(m: m).transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.8, anchor: .top)), removal: .opacity))
                }
                if m.mode == .peek, let lesson = m.lookLesson { LookLessonCard(lesson: lesson).transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top))) }
                else if m.mode == .peek {
                    // Same as the open panel below: laid out once at full size, revealed by the glass, a short fade.
                    PeekCard(m: m)
                        .frame(width: max(m.peekSize.width - 36, 100), height: max(m.peekSize.height - m.notch.height, 20), alignment: .top)
                        .transition(.opacity.animation(.easeOut(duration: 0.1)))
                }
                if m.mode == .listen { ListeningCard(m: m).transition(.blurFade) }
                // Laid out once at its full open size and revealed by the glass growing over it (the clip below), with
                // only a short fade. Scaling and re-laying-out the whole panel on every frame of the spring missed 80–200
                // frames per dozen moves; this misses about 30. (Keeping it alive while closed was tried too: the first
                // frame came sooner, but the hidden panel was then laid out during every other move.)
                if m.mode == .open {
                    OpenPanel(m: m)
                        .frame(width: max(m.openWidth - 36, 100), height: max(m.openSize.height - m.notch.height, 40), alignment: .top)
                        .transition(.opacity.animation(.easeOut(duration: 0.1)))
                }
            }
            .padding(.horizontal, m.mode == .rest ? 0 : 18)
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipShape(shape)
        }
        .frame(width: size.width, height: size.height)
        .background(alignment: .top) {
            // Behind the notch, so the pieces seem to fall out from under it.
            ConfettiBurst(started: m.confetti, seed: m.confettiSeed, notch: CGSize(width: size.width, height: size.height), tint: Theme.accent)
                .frame(width: 760, height: 560, alignment: .top)
        }
        .animation(Theme.spring, value: m.mode)
        .animation(Theme.spring, value: m.live)
        .animation(Theme.spring, value: m.turns.isEmpty)
        .animation(Theme.spring, value: m.playing == nil)
        // While an answer is being written a new line lands several times a second: the long spring would never
        // come to rest, and the glass (gradients, rim, shadow) would be redrawn on every frame of it. A short ease per
        // line settles between lines; the spring is for everything else that changes the height (a card arriving with
        // the short ease dropped frames, so `writing` is only true while words are actually arriving).
        .animation(m.writing ? .easeOut(duration: 0.12) : Theme.spring, value: m.talkHeight)
        .animation(.spring(response: 0.38, dampingFraction: 0.68), value: m.dropHover)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: m.swallowing)
        .animation(.easeOut(duration: 0.18), value: m.gaze)
        .animation(Theme.spring, value: m.lookLesson)
        .animation(Theme.spring, value: m.tasks.map(\.id))
        .animation(Theme.spring, value: m.timer)
        .animation(Theme.spring, value: m.attachments)
        .animation(Theme.spring, value: m.showLyrics)
        .animation(Theme.island, value: m.heard.count > 46)
        .animation(Theme.snappy, value: m.dictating)
        .animation(Theme.spring, value: m.showClips)
        .animation(Theme.spring, value: m.activities.map(\.id))
        .animation(Theme.snappy, value: m.swiped)
        .animation(Theme.spring, value: m.tucked)
        .animation(.spring(response: 0.32, dampingFraction: 0.62), value: m.hover)
        .animation(.easeInOut(duration: 0.4), value: m.activity == .idle)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .id(prefs.accent) // a new accent repaints everything
    }

    private var showsEars: Bool { m.mode != .rest || m.live }
    /// Shua is thinking or talking with the notch open: the ear offers Stop.
    private var openBusy: Bool {
        if case .thinking = m.activity { return true }
        return m.activity == .speaking
    }
    /// The peek is the music player (not a sheet, the wake glance or a lesson).
    private var musicPeek: Bool { m.mode == .peek && m.playing != nil && m.brief == nil && !m.wakeGlance && m.lookLesson == nil }
    /// Resting with music on and Shua quiet: the ears are the song (cover left, its beat right), like a living island.
    /// Resting and quiet, a live activity takes the ears (a timer and Shua at work come first; it beats the music).
    private var activityEars: Bool { m.mode == .rest && m.activity == .idle && m.timer == nil && m.swiped == nil && !m.activities.isEmpty }
    private var musicEars: Bool { prefs.musicEars && !OrbHome.enabled && m.mode == .rest && m.activity == .idle && m.playing?.playing == true }

    /// The row level with the camera housing. Resting, each ear holds one thing, centred in it; open, the left side has
    /// Shua and what it's doing, the right side the buttons. Nothing is ever drawn behind the camera.
    private var header: some View {
        let resting = m.mode == .rest
        return HStack(spacing: 0) {
            HStack(spacing: 8) {
                if showsEars { leftEar.transition(.opacity.combined(with: .scale(scale: 0.6))) }
                if m.mode == .listen {
                    Text(m.dictating != nil ? "Dictating" : m.activity == .listening ? "Listening" : m.statusLine)
                        .font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink.opacity(0.85)).lineLimit(1)
                        .contentTransition(.opacity).transition(.opacity)
                } else if m.mode == .open && m.activity != .idle {
                    // Open, the ears hold buttons: the wave sits here, beside what Shua is doing.
                    Bars(activity: m.activity, level: m.level, music: false).transition(.opacity.combined(with: .scale(scale: 0.7)))
                    Text(m.statusLine).font(Theme.font(12, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                        .contentTransition(.opacity).transition(.opacity)
                }
            }
            .frame(width: resting ? NotchModel.ear : nil, alignment: resting ? .center : .leading)
            .frame(maxWidth: resting ? nil : .infinity, alignment: .leading)
            Color.clear.frame(width: m.notch.width - (resting ? 0 : 16))
            HStack(spacing: 6) {
                if m.mode == .open {
                    if openBusy {
                        IconButton(symbol: "stop.fill", help: "Stop", tint: .red) { m.stop() }
                            .transition(.scale.combined(with: .opacity))
                    }
                    // Two quiet glass buttons; everything else lives one click away in the menu. Esc or a click outside closes.
                    // Shua's voice, on or off: one tap. Turning it back on, Shua says so out loud.
                    IconButton(symbol: m.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", help: m.muted ? "Turn Shua's voice on" : "Mute Shua's voice", tint: m.muted ? Theme.dim : Theme.accent) {
                        withAnimation(Theme.spring) { m.muted.toggle() }
                    }
                    .contentTransition(.symbolEffect(.replace))
                    // Clipboard and a new conversation live in the menu: the ears stay quiet.
                    MoreMenu(m: m)
                } else if m.mode == .peek {
                    if m.activity != .idle { Bars(activity: m.activity, level: m.level, music: false) }
                    else if musicPeek, let p = m.playing {
                        // The full player draws its own wave in this ear; the slim one borrows the header's.
                        if m.peekCompact { Bars(activity: .idle, level: 0, music: p.playing, tint: p.tint) }
                    } else { PeekStatus() }
                } else if m.mode == .listen {
                    if let since = m.listenStarted { ListenClock(since: since) }
                    Circle().fill(Color.red).frame(width: 7, height: 7).shadow(color: .red.opacity(0.8), radius: 4)
                        .opacity(m.activity == .listening ? 1 : 0.3)
                } else if m.watching {
                    Circle().fill(Color.red).frame(width: 7, height: 7).shadow(color: .red.opacity(0.9), radius: 4)
                        .transition(.scale.combined(with: .opacity)).help("Shua is watching what you click, to learn it. Say what to call it, or \"stop watching\".")
                } else if m.tucked && m.mode == .rest && m.activity == .idle {
                    // An answer is waiting where you left it.
                    Circle().fill(Theme.glow).frame(width: 7, height: 7).shadow(color: Theme.accent.opacity(0.9), radius: 4)
                        .transition(.scale.combined(with: .opacity)).help("Shua's answer is waiting: rest the pointer here")
                } else if m.dropHover {
                    Image(systemName: "plus").font(.system(size: 12, weight: .heavy)).foregroundStyle(Theme.accent)
                } else if let timer = m.timer, m.activity == .idle {
                    TimerText(timer: timer, size: 12)
                } else if activityEars, let a = m.activities.last {
                    Text(a.short).font(Theme.font(12, .semibold)).foregroundStyle(a.tint).monospacedDigit().lineLimit(1)
                        .minimumScaleFactor(0.7).contentTransition(.numericText())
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
        if m.mode == .rest, let way = m.swiped {
            Image(systemName: way == "next" ? "forward.fill" : way == "previous" ? "backward.fill" : "chevron.down")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(m.playing?.tint ?? Theme.accent)
                .transition(.scale.combined(with: .opacity))
        } else if m.mode == .rest && m.dropHover {
            Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.glow)
                .symbolEffect(.bounce, options: .repeating)
        } else if activityEars, let a = m.activities.last {
            ActivityGlyph(a: a).transition(.scale.combined(with: .opacity))
        } else if musicEars, let p = m.playing {
            TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                let beat = MusicLevels.shared.pulse(ctx.date.timeIntervalSinceReferenceDate)
                CoverArt(image: p.art, size: 22, radius: 6)
                    .scaleEffect(1 + beat * 0.07)
                    .shadow(color: p.tint.opacity(0.35 + 0.45 * beat), radius: 2 + 5 * beat)
            }
        } else if m.mode == .rest, let timer = m.timer, m.activity == .idle {
            TimerRing(timer: timer, size: 16)
        } else if m.mode == .listen, let d = m.dictating, let icon = d.icon {
            // Dictating: the app your words are going into.
            Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                .shadow(color: Theme.accent.opacity(0.5), radius: 4)
        } else if musicPeek, let p = m.playing {
            // Music peek: the cover is the left ear (slim), or the full player's big cover reaches up into it.
            if m.peekCompact { CoverArt(image: p.art, size: 22, radius: 6).shadow(color: p.tint.opacity(0.5), radius: 4) }
        } else if m.mode == .peek {
            Button(action: m.talk) {
                if prefs.celebrate, m.activity == .idle, m.playing?.playing == true {
                    // Party notch: Shua nods along to the beat.
                    TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                        let beat = MusicLevels.shared.pulse(ctx.date.timeIntervalSinceReferenceDate)
                        ShuaFace(activity: m.activity, level: m.level, size: 19, mood: m.mood, lookX: m.lookX)
                            .offset(y: -2.2 * beat).rotationEffect(.degrees(sin(ctx.date.timeIntervalSinceReferenceDate * 3.1) * 5 * beat))
                    }
                } else {
                    ShuaFace(activity: m.activity, level: m.level, size: 19, mood: m.mood, lookX: m.lookX)
                }
            }
            .buttonStyle(PressStyle()).help("Talk to Shua (hold ⌃⌥)")
        } else {
            ShuaFace(activity: m.activity, level: m.level, size: m.mode == .rest ? 17 : 19, mood: m.mood, lookX: m.lookX)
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
            if let b = Battery.read(), b.charging || b.percent <= 20 {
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
                    // Below the notch the glass lifts to a deep slate you can see into, instead of near-black.
                    .init(color: Color(red: 0.07, green: 0.075, blue: 0.095).opacity(look == .tinted ? 0.60 : 0.74), location: min(0.95, solidTop + 0.22)),
                    .init(color: Color(red: 0.085, green: 0.09, blue: 0.12).opacity(look == .tinted ? 0.66 : 0.80), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Theme.deep.opacity(look == .tinted ? 0.44 : 0.22), .clear], center: .bottomTrailing, startRadius: 0, endRadius: look == .tinted ? 420 : 340)
                RadialGradient(colors: [Theme.accent.opacity(look == .tinted ? 0.20 : 0.10), .clear], center: .topLeading, startRadius: 0, endRadius: 260)
            }
        }
    }
}

/// What the notch is made of: black at rest (one piece with the screen's notch); open, real Liquid Glass below the
/// black band on macOS 26+ (the desktop bends and glints through it), or the older hand-drawn looks.
struct NotchBody<S: Shape>: View {
    var open: Bool
    var solidTop: CGFloat
    var look: Prefs.NotchLook
    var shape: S
    var body: some View {
        if #available(macOS 26, *), look == .liquid, open, !Glass.flat {
            ZStack {
                Color.black.opacity(0.18)
                Color.clear.glassEffect(.regular.tint(Color(red: 0.05, green: 0.055, blue: 0.08).opacity(0.45)), in: shape)
            }
        } else {
            Glass(frosted: open, solidTop: solidTop, look: look == .liquid ? .glass : look)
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
            .scaleEffect(configuration.isPressed ? 0.90 : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(Theme.snappy, value: configuration.isPressed)
            // Every button in Shua gives the same small tap under your finger as it goes down.
            .onChange(of: configuration.isPressed) { _, down in if down { Feedback.press() } }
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
        Button(action: action) { GlassCircle(symbol: symbol, hover: hover, tint: tint) }
            .buttonStyle(PressStyle())
            .help(help)
            .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }
}

/// A small round button of dark glass: lit from above, a hairline rim brighter at the top, the symbol lifting on hover.
struct GlassCircle: View {
    var symbol: String
    var hover: Bool
    var tint: Color = Theme.dim
    var size: CGFloat = 26
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(hover ? Color.white : tint)
            .frame(width: size, height: size)
            .background(
                Circle().fill(LinearGradient(colors: [.white.opacity(hover ? 0.20 : 0.12), .white.opacity(hover ? 0.10 : 0.05)], startPoint: .top, endPoint: .bottom))
            )
            .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6))
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1.5)
            .contentShape(Circle())
    }
}

/// Mute, chats, settings and close, tucked into one menu so the open notch stays calm. A plain button popping a
/// native menu keeps the glass look (a SwiftUI Menu restyles its label).
struct MoreMenu: View {
    @ObservedObject var m: NotchModel
    @State private var hover = false
    var body: some View {
        Button { pop() } label: { GlassCircle(symbol: "ellipsis", hover: hover) }
            .buttonStyle(PressStyle())
            .help("More")
            .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
    }

    private func pop() {
        let menu = NSMenu()
        menu.appearance = NSAppearance(named: .darkAqua)
        func item(_ title: String, _ symbol: String, _ run: @escaping () -> Void) {
            let i = ClosureItem(title: title, key: "", run)
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(i)
        }
        item(m.muted ? "Unmute Shua" : "Mute Shua", m.muted ? "speaker.wave.2" : "speaker.slash") { m.muted.toggle() }
        // No guest mode (owner, 2026-12-15): only "End Guest Mode", should it ever be on.
        if m.guest { item("End Guest Mode", "person.fill.checkmark") { m.setGuest(false) } }
        item("New Conversation", "square.and.pencil") { m.newChat() }
        item(Guide.on ? "Stop Guiding (Shua Clicks Again)" : "Guide Me (I Click)", "hand.point.up.left") { Guide.on.toggle() }
        item(m.showClips ? "Hide Clipboard" : "Clipboard History", "doc.on.clipboard") { withAnimation(Theme.spring) { m.showClips.toggle() } }
        if !m.guest { item("All Chats", "bubble.left.and.bubble.right") { m.openChats() } }
        menu.addItem(.separator())
        item("Settings…", "gearshape") { m.openSettings() }
        item("Close", "xmark") { m.close() }
        menu.popUp(positioning: nil, at: NSPoint(x: NSEvent.mouseLocation.x - 8, y: NSEvent.mouseLocation.y - 14), in: nil)
    }
}

// MARK: - Peek: what's playing (with real controls), or the time and what's next

struct PeekCard: View {
    @ObservedObject var m: NotchModel
    var body: some View {
        Group {
            if let brief = m.brief { BriefSheet(m: m, card: brief) }
            else if m.wakeGlance {
                VStack(spacing: 10) {
                    WakeGlance()
                    if let offer = m.offer { OfferStrip(offer: offer, take: { m.takeOffer(offer) }, dismiss: m.dismissOffer).transition(.liquid) }
                }
            }
            else {
                VStack(spacing: 6) {
                    if let p = m.playing {
                        if m.peekCompact { IslandMini(p: p).padding(.top, 2).transition(.opacity) }
                        else { IslandPlayer(p: p, m: m, band: m.notch.height).padding(.top, 10 - m.notch.height - 6).transition(.opacity) }
                    }
                    if let t = m.timer { TimerRow(timer: t, pause: m.pauseTimer, adjust: m.adjustTimer, scrub: m.scrubTimer, stop: m.cancelTimer) }
                    ForEach(m.activities.suffix(3).reversed()) { a in
                        ActivityRow(a: a, end: { m.endActivity(a.id) }, tap: a.ask.map { q in { m.endActivity(a.id); m.submit(q) } } ?? (a.path == nil ? nil : { m.openActivity(a, false) }),
                                    reveal: a.path == nil ? nil : { m.openActivity(a, true) })
                    }
                    // No shortcut chips or tiles: like Skydive, you just say or type what you want.
                    if m.playing == nil { idleTop.transition(.opacity) }
                }
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func music(_ p: NotchModel.Playing) -> some View {
        PlayerCard(p: p, m: m, place: .notch).padding(.top, 2)
    }


    /// Nothing playing: what's next today, and one way in. (The time is already in the menu bar.)
    private var idleTop: some View {
        VStack(alignment: .leading, spacing: 10) {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                if let next = NextEvent.read(), next.when > ctx.date {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                        Text(next.title).font(Theme.font(13, .semibold)).foregroundStyle(.white).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(next.when, format: .dateTime.hour().minute()).font(Theme.font(12, .medium)).foregroundStyle(.white.opacity(0.55)).monospacedDigit()
                    }
                    .padding(.horizontal, 4)
                }
            }
            HStack(spacing: 10) {
                Button(action: { Prefs.shared.notchChat ? m.open() : m.openChat() }) {
                    HStack(spacing: 9) {
                        Image(systemName: "sparkle").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent)
                        Text("Ask Shua anything").font(Theme.font(13, .medium)).foregroundStyle(.white.opacity(0.7))
                        Spacer(minLength: 8)
                        Text("⌥Space").font(Theme.font(11, .medium)).foregroundStyle(.white.opacity(0.4))
                    }
                    .padding(.horizontal, 13).frame(height: 32)
                    .glassCapsule(interactive: true)
                }
                .buttonStyle(PressStyle())
                Button(action: m.talk) {
                    Image(systemName: "waveform").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .glassCircle(tint: Theme.accent, interactive: true)
                }
                .buttonStyle(PressStyle()).help("Talk (or hold ⌃⌥)")
            }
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
        ("wrench.and.screwdriver.fill", "Fix this", "Look at my screen: if there's an error, explain the cause in one line and fix it; if it's code or writing, fix what's wrong and tell me what you changed."),
        ("text.magnifyingglass", "Explain", "Explain this simply."),
        ("arrowshape.turn.up.left.fill", "Draft reply", "Draft a reply to the message or email on my screen, in my voice, short. Show it to me and copy it; don't send it."),
        ("sun.max.fill", "My day", "What's next for me today: my next meetings, reminders due and anything urgent, in a schedule card."),
        ("pencil.and.scribble", "Rewrite", "Rewrite the selected text so it's clearer and tighter, same meaning and tone, and paste it over the selection."),
        ("doc.text", "Summarize", "Summarize what's on my screen in three short lines."),
        ("timer", "Focus 25", "Start a 25 minute focus timer."),
        ("viewfinder", "Grab", "__grab"),
        ("doc.on.clipboard", "Clipboard", "__clips"),
    ]
    /// The tools you reach for most come first (taps counted on this Mac, fading by half every two weeks).
    private var ordered: [(String, String, String)] {
        let uses = UserDefaults.standard.dictionary(forKey: "shua.chipUses") as? [String: Double] ?? [:]
        return actions.enumerated().sorted { a, b in
            let ua = uses[a.element.1] ?? 0, ub = uses[b.element.1] ?? 0
            return ua != ub ? ua > ub : a.offset < b.offset
        }.map(\.element)
    }

    static func used(_ label: String) {
        let d = UserDefaults.standard
        var uses = d.dictionary(forKey: "shua.chipUses") as? [String: Double] ?? [:]
        let last = d.double(forKey: "shua.chipUsesAt"), now = Date().timeIntervalSince1970
        if last > 0 { let decay = pow(0.5, (now - last) / (14 * 86_400)); uses = uses.mapValues { $0 * decay } }
        uses[label, default: 0] += 1
        d.set(uses, forKey: "shua.chipUses"); d.set(now, forKey: "shua.chipUsesAt")
    }

    var body: some View {
        HStack(spacing: 6) {
            // The everyday tools scroll sideways (edges fade), so labels never truncate.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ordered.filter { m.timer == nil || $0.0 != "timer" }, id: \.1) { a in
                        Chip(symbol: a.0, text: a.1) {
                            Self.used(a.1)
                            switch a.2 {
                            case "__grab": m.startGrab()
                            case "__clips": m.open(); withAnimation(Theme.spring) { m.showClips = true }
                            default: m.submit(a.2)
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
            .frame(height: 30)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.03), .init(color: .black, location: 0.92), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
            Spacer(minLength: 0)
        }
    }
}

/// What to do with the dropped files: the best guesses first (convert, shrink, cut out, GIF…), then Shua's own
/// (summarize, explain, chart). The first one glows: it's Shua's guess at what you dropped them for.
struct ShelfActions: View {
    @ObservedObject var m: NotchModel
    var body: some View {
        let kinds = m.attachments.map { url in FileKind.of(url.path, isFolder: (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true) }
        let actions = FileActions.suggest(kinds)
        let busy = m.shelfJobs.last?.running == true
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(actions.enumerated()), id: \.element.id) { i, a in
                    Chip(symbol: a.symbol, text: a.title, glow: i == 0) { m.fileAction(a) }
                        .disabled(busy && a.local)
                        .opacity(busy && a.local ? 0.45 : 1)
                }
            }
            .padding(.trailing, 24)
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
    }
}

/// The latest shelf job: a live progress bar while it runs, then the new files, ready to drag out of the notch.
struct ShelfResult: View {
    var job: NotchModel.ShelfJob
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: job.running ? job.symbol : job.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(job.running ? Theme.accent : job.ok ? Color.green : Color.orange)
                .symbolEffect(.pulse, isActive: job.running)
                .contentTransition(.symbolEffect(.replace))
            if job.running {
                Text(job.title + "…").font(Theme.font(11, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                if let p = job.progress {
                    ProgressView(value: p).progressViewStyle(.linear).tint(Theme.accent).frame(maxWidth: 140)
                    Text("\(Int(p * 100))%").font(Theme.font(11, .medium)).foregroundStyle(Theme.dim).monospacedDigit()
                } else {
                    ProgressView().controlSize(.mini)
                }
            } else if !job.outputs.isEmpty {
                ForEach(job.outputs.prefix(3), id: \.self) { url in
                    HStack(spacing: 5) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 15, height: 15)
                        Text(url.lastPathComponent).font(Theme.font(11, .medium)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(Capsule().fill(Color.green.opacity(0.14)))
                    .overlay(Capsule().strokeBorder(Color.green.opacity(0.3), lineWidth: 0.6))
                    .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                    .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
                    .help("Drag it anywhere · double-click to open")
                }
                if job.outputs.count > 3 { Text("+\(job.outputs.count - 3)").font(Theme.font(11, .medium)).foregroundStyle(Theme.dim) }
                Spacer(minLength: 4)
                Text(job.message).font(Theme.font(11)).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.tail)
                Button { NSWorkspace.shared.activateFileViewerSelecting(job.outputs) } label: {
                    Image(systemName: "folder").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.dim)
                }.buttonStyle(.plain).help("Show in Finder")
            } else {
                Text(job.message).font(Theme.font(11, .medium)).foregroundStyle(job.ok ? Theme.ink : Theme.dim).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .animation(Theme.spring, value: job)
    }
}

/// Files dropped on the notch, going with your next question.
struct Attachments: View {
    @ObservedObject var m: NotchModel
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(m.attachments.enumerated()), id: \.element) { i, url in
                HStack(spacing: 5) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 15, height: 15)
                    Text(url.lastPathComponent).font(Theme.font(11, .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                    Button { m.attachments.removeAll { $0 == url } } label: {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.dim)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 8).frame(height: 24)
                .glassCapsule()
                .modifier(PopIn(delay: 0.12 + Double(i) * 0.06))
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
            if m.showClips {
                ClipboardPanel(m: m).frame(height: 280).transition(.opacity.combined(with: .move(edge: .top)))
            } else if !m.turns.isEmpty {
                Conversation(m: m).frame(height: min(max(m.talkHeight, 40), m.answerLimit))
            }
            if !m.attachments.isEmpty {
                Attachments(m: m).frame(height: 24).transition(.opacity.combined(with: .move(edge: .bottom)))
                if let g = m.grab, m.attachments == [g] {
                    GrabChips(m: m).frame(height: 28).transition(.opacity.combined(with: .move(edge: .bottom)))
                } else {
                    ShelfActions(m: m).frame(height: 28).transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if let job = m.shelfJobs.last { ShelfResult(job: job).frame(height: 24).transition(.opacity.combined(with: .move(edge: .bottom))) }
            }
            if let t = m.tasks.last { TaskStrip(task: t, more: m.tasks.count - 1).frame(height: 24).transition(.opacity.combined(with: .move(edge: .bottom))) }
            ForEach(m.activities.suffix(2).reversed()) { a in
                ActivityRow(a: a) { m.endActivity(a.id) }.transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            // In its own island: the panel moves the island, and the text field inside never moves within it, so
            // AppKit doesn't redraw the field on every frame of the panel growing.
            // Talk-only: no foot at all (owner, 2026-12-15). You talk with the keys, Stop sits in the ear while Shua
            // works, and the chat window is ⌥Space or the menu.
            if Prefs.shared.notchChat { Island { InputBar(m: m).environment(\.colorScheme, .dark) }.frame(height: 42) }
        }
        .padding(.top, 8)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// A SwiftUI view in its own AppKit host. The parent moves the host as one layer; nothing inside is laid out or
/// redrawn because of the move. For content with AppKit controls (text fields) that sits on a moving edge.
struct Island<Content: View>: NSViewRepresentable {
    @ViewBuilder var content: () -> Content
    func makeNSView(context: Context) -> NSHostingView<Content> {
        let v = NSHostingView(rootView: content())
        v.sizingOptions = []
        return v
    }
    func updateNSView(_ v: NSHostingView<Content>, context: Context) { v.rootView = content() }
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
        .glass(12, tint: p.tint, level: .inset)
    }
}

struct Suggestions: View {
    @ObservedObject var m: NotchModel
    private let ideas: [(String, String)] = Tips.chips(day: Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 0).map { ($0.symbol, $0.text) }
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
    var glow = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.accent)
                Text(text).font(Theme.font(12, .medium)).foregroundStyle(Theme.ink.opacity(0.9)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 11).frame(height: 28)
            .glassCapsule(tint: glow ? Theme.accent : nil, selected: glow, interactive: true)
        }
        .buttonStyle(PressStyle())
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
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(m.turns.suffix(1)) { turn in TurnView(turn: turn, m: m).id(turn.id) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.top, 4).padding(.bottom, 6)
                .background(GeometryReader { g in Color.clear.preference(key: TalkHeight.self, value: g.size.height) })
            }
            .onChange(of: m.turns.last?.reply) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: m.turns.count) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: m.turns.last?.confirm) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: m.turns.last?.cards.count) { _, _ in follow(proxy) }
            .onChange(of: m.turns.last?.sources.count) { _, _ in follow(proxy) }
            .onChange(of: m.turns.last?.steps.count) { _, _ in follow(proxy) }
            .onChange(of: m.talkHeight) { _, _ in if m.turns.last?.done == false { proxy.scrollTo("end", anchor: .bottom) } }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
        .onPreferenceChange(TalkHeight.self) { h in Task { @MainActor in if abs(m.talkHeight - h) > 0.5 { m.talkHeight = h } } }
        // Only what has scrolled out of sight fades: an answer that fits is never dimmed at its edges.
        .mask(LinearGradient(stops: [.init(color: .black.opacity(overflowing ? 0 : 1), location: 0), .init(color: .black, location: overflowing ? 0.06 : 0), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom))
    }

    private var overflowing: Bool { m.talkHeight > m.answerLimit + 1 }

    /// A card or a source arrives a beat before the panel has grown for it: follow once now and once it has settled.
    private func follow(_ proxy: ScrollViewProxy) {
        withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
    }
}

struct TurnView: View {
    var turn: NotchModel.Turn
    @ObservedObject var m: NotchModel
    /// In the app's Chats page: always the quiet line, and follow-ups stay in the window instead of opening the notch.
    var inApp = false
    /// The orb's chat: always a chat, so your words are a bubble on the right.
    var bubbles = false
    /// The Chats page: Shua's side gets its orb beside it, the answer is plain text (no box), and finished steps
    /// fold into one quiet line.
    var page = false
    private var ask: (String) -> Void { inApp ? m.submitInApp : m.submit }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if turn.asked.isEmpty {
                // Shua spoke first (a reminder, a meeting, a finished task).
                Label("Shua", systemImage: "bell.fill").font(Theme.font(12, .semibold)).foregroundStyle(Theme.accent)
            } else {
            if (inApp || !Prefs.shared.notchChat) && !bubbles {
                // Talk-only notch: what you said is a quiet line above the answer, not a chat bubble.
                HStack(spacing: 6) {
                    Image(systemName: turn.steered ? "arrow.triangle.turn.up.right.diamond.fill" : turn.spoken ? "waveform" : "text.cursor").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent)
                    Text(turn.asked).font(Theme.font(12.5, .medium)).foregroundStyle(Theme.dim).lineLimit(2).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    if let t = turn.tier { TierTag(tier: t) }
                }
                .padding(.horizontal, 4).padding(.top, 2)
                .liquidIn()
            } else {
            HStack {
                Spacer(minLength: 44)
                HStack(spacing: 6) {
                    if turn.spoken { Image(systemName: "waveform").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent) }
                    if turn.looked { Image(systemName: "eye.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent) }
                    if turn.steered { Image(systemName: "arrow.triangle.turn.up.right.diamond.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent).help("Changed what Shua was doing") }
                    Text(turn.asked).font(Theme.font(13, .medium)).foregroundStyle(Theme.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .bubble(mine: true)
                .liquidIn()
            }
            }
            }
            if page {
                HStack(alignment: .top, spacing: 12) {
                    ShuaAvatar(size: 28, working: !turn.done && turn.failed == nil && turn.confirm == nil)
                    shuaSide
                }
            } else {
                shuaSide
            }
        }
        .animation(Theme.liquid, value: turn.steps.isEmpty)
        .animation(Theme.liquid, value: turn.sources.isEmpty)
        .animation(Theme.liquid, value: turn.reply.isEmpty)
        .animation(Theme.liquid, value: turn.confirm)
        .animation(Theme.liquid, value: turn.failed)
    }

    /// Shua's side of the exchange: what it did, what it read, its answer, its cards.
    @ViewBuilder private var shuaSide: some View {
        VStack(alignment: .leading, spacing: 10) {
                // Once the answer is in, the source trail already says what was searched and read: the research steps go.
                let steps = turn.done && !turn.sources.isEmpty ? turn.steps.filter { !$0.hasPrefix("Searching") && !$0.hasPrefix("Reading") } : turn.steps
                if page && turn.done {
                    if !steps.isEmpty { DoneSteps(steps: steps) }
                } else if !steps.isEmpty || (turn.progress != nil && !turn.done) {
                    HStack(spacing: 6) {
                        if let p = turn.progress, !turn.done { StepCount(step: p.step, total: p.total) }
                        FlowSteps(steps: steps, active: turn.done ? nil : turn.step)
                    }
                    .transition(.liquid)
                }
                if !turn.sources.isEmpty { SourceTrail(sources: turn.sources, locked: m.locked).transition(.liquid) }
                // Shua's side of the conversation: its own bubble on the left, growing as the words arrive.
                if !turn.reply.isEmpty {
                    // The reading surface: the full width of the notch, so lines run long and the answer stays short.
                    VStack(alignment: .leading, spacing: 6) {
                        StreamingText(text: turn.reply, done: turn.done)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, page ? 0 : 15).padding(.vertical, page ? 2 : 12)
                            .modifier(ReplyBubble(on: !page))
                        if turn.done && turn.failed == nil && turn.confirm == nil && !m.locked {
                            AnswerActions(reply: turn.reply, acted: AnswerActions.acted(turn.steps), ask: ask).transition(.opacity)
                        }
                    }
                    .transition(.liquid)
                } else if !turn.done && turn.failed == nil && turn.confirm == nil {
                    HStack(spacing: 0) {
                        Thinking().padding(.horizontal, 13).padding(.vertical, 7).bubble(mine: false)
                        Spacer(minLength: 0)
                    }
                    .transition(.liquid)
                }
                ForEach(turn.cards) { card in
                    AnswerCardView(card: card, handlers: CardHandlers(ask: ask, timer: { s, l in m.startTimer(s, l) }))
                        .transition(.liquid)
                }
                if let p = turn.plan { PlanCardView(m: m, plan: p, title: turn.planTitle, locked: turn.planLocked, at: turn.progress?.step).transition(.liquid) }
                if let c = turn.confirm { ConfirmCard(confirm: c) { ok in m.answer(c.id, ok) }.transition(.liquid) }
                if let c = turn.check { CheckBadge(check: c).transition(.liquid) }
                if let l = turn.lesson { LessonChip(text: l).transition(.liquid) }
                if let f = turn.failed {
                    Label(f, systemImage: "exclamationmark.triangle.fill").font(Theme.font(12)).foregroundStyle(Color.orange.opacity(0.9))
                        .fixedSize(horizontal: false, vertical: true).transition(.liquid)
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Under a finished answer, only what's worth a tap: copy it; undo it if Shua changed something; and when the answer
/// is a how-to, have Shua do it for you or point you through it on screen.
struct AnswerActions: View {
    var reply: String
    /// Shua did something (played music, worked in an app, moved files), not just answered.
    var acted = false
    var ask: (String) -> Void

    /// Steps that are only looking things up don't count as doing.
    static func acted(_ steps: [String]) -> Bool {
        steps.contains { s in !["Searching", "Reading", "Thinking", "Making a card", "Looking"].contains { s.hasPrefix($0) } }
    }

    /// The answer tells you how to do something on the Mac.
    static func howTo(_ reply: String) -> Bool {
        let t = reply.lowercased()
        if t.range(of: #"(?m)^\s*(1\.|1\)|step 1)"#, options: .regularExpression) != nil { return true }
        return ["click ", "open ", "go to ", "press ", "select ", "choose ", "tap "].filter { t.contains($0) }.count >= 2
    }
    @State private var copied = false
    var body: some View {
        HStack(spacing: 6) {
            chip(copied ? "Copied" : "Copy", copied ? "checkmark" : "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(AnswerText.prepare(reply, streaming: false), forType: .string)
                withAnimation(Theme.snappy) { copied = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation(Theme.snappy) { copied = false } }
            }
            if acted {
                chip("Undo", "arrow.uturn.backward") { ask("Undo that.") }
            } else if Self.howTo(reply) {
                chip("Do it for me", "hand.tap.fill") { ask("Do that for me.") }
                chip("Show me where", "hand.point.up.left.fill") { ask("Show me how to do that: point at each step on my screen and I'll click.") }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 4)
    }

    private func chip(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 9.5, weight: .bold)).contentTransition(.symbolEffect(.replace))
                Text(title).font(Theme.font(11, .medium))
            }
            .foregroundStyle(Theme.ink.opacity(0.62))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .glassCapsule(level: .inset)
        }
        .buttonStyle(PressStyle())
    }
}

/// "3 of 7": a ring that fills as Shua works through a task it planned.
struct StepCount: View {
    var step: Int
    var total: Int
    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.15), lineWidth: 2)
                Circle().trim(from: 0, to: CGFloat(step) / CGFloat(max(total, 1)))
                    .stroke(Theme.glow, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            .frame(width: 11, height: 11)
            Text("\(step) of \(total)").font(Theme.font(11, .semibold)).foregroundStyle(Theme.ink).monospacedDigit()
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 8).frame(height: 24)
        .glassCapsule(tint: Theme.accent)
        .animation(Theme.snappy, value: step)
    }
}

/// What Shua has done and is doing, as a trail: finished steps ticked, the live one lit with light moving through it.
/// The trail scrolls sideways and follows its end, so a step's words are never cut short.
struct FlowSteps: View {
    var steps: [String]
    var active: String?
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                        let live = step == active && i == steps.count - 1
                        HStack(spacing: 5) {
                            if live { PulseDot() }
                            else { Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.accent.opacity(0.85)).transition(.scale.combined(with: .opacity)) }
                            Text(step).font(Theme.font(11, .medium)).foregroundStyle(live ? Theme.ink : Theme.dim).lineLimit(1).fixedSize().shimmer(live)
                        }
                        .padding(.horizontal, 9).frame(height: 24)
                        .glassCapsule(tint: live ? Theme.accent : nil)
                        .animation(Theme.snappy, value: live)
                        .id(i)
                        .liquidIn()
                    }
                    Color.clear.frame(width: 14, height: 1).id("end")
                }
                .padding(.vertical, 2)
            }
            .onChange(of: steps.count) { _, _ in withAnimation(Theme.liquid) { proxy.scrollTo("end", anchor: .trailing) } }
            .onAppear { proxy.scrollTo("end", anchor: .trailing) }
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.93), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
    }
}

/// A bead of the accent, breathing: something is happening right now.
struct PulseDot: View {
    @State private var on = false
    var body: some View {
        Circle().fill(Theme.glow).frame(width: 6, height: 6)
            .scaleEffect(on ? 1.15 : 0.7)
            .shadow(color: Theme.accent.opacity(on ? 0.9 : 0.2), radius: on ? 4 : 1)
            .frame(width: 9, height: 9)
            .onAppear { withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { on = true } }
    }
}

/// Before the first word: three beads rolling like a slow wave.
struct Thinking: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    let w = 0.5 + 0.5 * sin(t * 4.2 - Double(i) * 0.9)
                    Circle().fill(Theme.glow).frame(width: 6, height: 6)
                        .scaleEffect(0.7 + 0.45 * w)
                        .offset(y: -2.5 * w)
                        .opacity(0.35 + 0.65 * w)
                        .shadow(color: Theme.accent.opacity(0.6 * w), radius: 3)
                }
            }
        }
        .frame(height: 18)
        .padding(.leading, 2)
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
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !confirm.detail.isEmpty {
                Text(confirm.detail).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.ink.opacity(0.8))
                    .lineLimit(5).textSelection(.enabled)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .glass(9, level: .inset)
            }
            if confirm.opinion != nil || Prefs.shared.secondOpinion { OpinionLine(opinion: confirm.opinion).animation(Theme.liquid, value: confirm.opinion) }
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
        .glass(16, tint: Theme.accent, selected: true)
    }
}

struct PillStyle: ButtonStyle {
    var primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(13, .semibold))
            .foregroundStyle(primary ? Color.black : Theme.ink)
            .padding(.horizontal, 14).frame(height: 28)
            .background { if primary { Capsule().fill(Theme.glow).shadow(color: Theme.accent.opacity(0.45), radius: 7) } else { Color.clear.glassCapsule() } }
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .animation(Theme.snappy, value: configuration.isPressed)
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
                    LiveTranscript(text: m.heard, placeholder: "Listening…", size: 14, lines: 1, maxChars: 58)
                } else {
                    // Our own placeholder: macOS draws a field's prompt in its own faint grey, whatever colour it's given.
                    if m.input.isEmpty {
                        Text(m.guest ? "Guest mode: nothing is remembered" : m.turns.isEmpty ? "Ask Shua anything, or hold ⌃⌥ to talk" : "Reply, or ask something new")
                            .font(Theme.font(14.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).allowsHitTesting(false)
                    }
                    TextField("", text: $m.input)
                        .textFieldStyle(.plain)
                        .font(Theme.font(14.5))
                        .foregroundStyle(Theme.ink)
                        .focused($focused)
                        .onSubmit { send() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Return sends: shown once you start typing.
            if !m.input.isEmpty && m.activity != .listening {
                Text("↩").font(Theme.font(11, .semibold)).foregroundStyle(Theme.dim)
                    .frame(width: 20, height: 20).glassCapsule(level: .inset).transition(.opacity)
            }
            if busy || m.activity == .speaking {
                Button(action: m.stop) {
                    Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.ink)
                        .frame(width: 30, height: 30).glassCircle(interactive: true)
                }.buttonStyle(PressStyle()).help("Stop").transition(.scale(scale: 0.5).combined(with: .opacity))
            }
            Button(action: m.talk) {
                ZStack {
                    if m.activity == .listening { Circle().fill(Theme.glow).shadow(color: Theme.accent.opacity(0.5), radius: 6) }
                    else { Color.clear.glassCircle(interactive: true) }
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
                        .frame(width: 30, height: 30).background(Circle().fill(Theme.glow).shadow(color: Theme.accent.opacity(0.5), radius: 6))
                }.buttonStyle(PressStyle()).help("Send").transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .padding(.leading, 6).padding(.trailing, 6).padding(.vertical, 6)
        .glass(21, level: .inset)
        .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous).strokeBorder(Theme.accent.opacity(focused ? 0.5 : 0), lineWidth: 1)
            .shadow(color: Theme.accent.opacity(focused ? 0.55 : 0), radius: 6).allowsHitTesting(false))
        .animation(Theme.hover, value: focused)
        .animation(Theme.spring, value: m.input.isEmpty)
        .animation(Theme.spring, value: busy || m.activity == .speaking)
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

/// A background build or task, live: a spinner, its name and what it's doing right now.
struct TaskStrip: View {
    let task: NotchModel.LiveTask
    let more: Int
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
            Text(task.title).font(Theme.font(12, .semibold)).foregroundStyle(.white).lineLimit(1)
            Text(task.step).font(Theme.font(12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.middle)
                .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: task.step)
            Spacer(minLength: 4)
            if more > 0 { Text("+\(more)").font(Theme.font(11, .semibold)).foregroundStyle(.white.opacity(0.5)) }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .glassCapsule()
    }
}

/// Content arriving as the island grows: it comes into focus from a soft blur, slightly small and up, then settles.
struct BlurFade: ViewModifier {
    var on: Bool
    func body(content: Content) -> some View {
        // No blur: blurring the whole panel while it grows made the render server redraw it off screen on every frame
        // (about a quarter of the frames missed while opening). Fade, a small scale and a short rise read the same.
        content.opacity(on ? 0 : 1).scaleEffect(on ? 0.94 : 1, anchor: .top).offset(y: on ? -6 : 0)
    }
}

extension AnyTransition {
    static var blurFade: AnyTransition {
        .asymmetric(insertion: .modifier(active: BlurFade(on: true), identity: BlurFade(on: false)).animation(.spring(response: 0.3, dampingFraction: 0.9)),
                    removal: .modifier(active: BlurFade(on: true), identity: BlurFade(on: false)).animation(.easeIn(duration: 0.1)))
    }
}

/// Shua's reply as it streams: text arrives at a steady pace (bursts from the model are smoothed out) and each new
/// word fades up from transparent, so the answer reads like it's being written. Markdown renders throughout.
struct StreamingText: View {
    let text: String
    let done: Bool
    @StateObject private var reveal = Reveal()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reveal.settled)) { ctx in
            // One Text per paragraph: only the paragraph being written changes from frame to frame, so the finished
            // ones above it are not typeset or drawn again.
            VStack(alignment: .leading, spacing: 11) {
                ForEach(reveal.render(now: ctx.date.timeIntervalSinceReferenceDate)) { piece in Paragraph(piece: piece).equatable() }
            }
        }
        .onAppear { reveal.update(text, done: done, animate: !done) }
        .onChange(of: text) { _, t in reveal.update(t, done: done, animate: true) }
        .onChange(of: done) { _, d in reveal.update(text, done: d, animate: true) }
    }

    struct Piece: Identifiable, Equatable { let id: Int; let text: AttributedString }

    struct Paragraph: View, Equatable {
        let piece: Piece
        var body: some View {
            Text(piece.text)
                .font(Theme.font(14.5))
                .lineSpacing(4)
                .tint(Theme.accent)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                // New words replace the old text outright: no cross-fade between two full drawings of it.
                .contentTransition(.identity)
        }
    }

    @MainActor
    final class Reveal: ObservableObject {
        /// Paragraphs as ranges of character positions (blank lines between them left out).
        private var paras: [Range<Int>] = []
        /// Finished and not-yet-shown paragraphs, kept so the same value is handed to SwiftUI every frame.
        private var kept: [Int: (hidden: Bool, text: AttributedString)] = [:]
        /// Paragraphs sliced since the last parse (their text can't have changed in between).
        private var fresh = Set<Int>()
        private var parsedAt = 0.0

        private var full = AttributedString()
        private var chars: [AttributedString.Index] = []
        /// When each character became visible (by position in the parsed text).
        private var shownAt: [Double] = []
        private var shown = 0.0
        private var last = 0.0
        @Published var settled = true
        private var settling = false
        private static let fade = 0.32
        /// The fade runs in a few steps, not one per letter: every see-through run of letters costs a full blend when
        /// the text is drawn, so settled text is opaque and at most this many runs are mid-fade.
        private static let steps = 5
        private static let ink = Color(white: 0.95)
        private static let code = Color(white: 0.82)
        private var raw = "", rawDone = false, dirty = false

        /// Which characters are part of a link: they keep the accent as they fade in.
        private var linked: [Bool] = []

        /// Several pieces can arrive between two frames: the text is parsed once, when the next frame draws.
        func update(_ raw: String, done: Bool, animate: Bool) {
            self.raw = raw; rawDone = done; dirty = true
            if !animate { parse(force: true); shown = Double(chars.count); shownAt = Array(repeating: 0, count: chars.count) }
            if settled { settled = false }
        }

        /// While words pour in, parsing 20 times a second is plenty: the reveal trails the text by more than that.
        private func parse(force: Bool = false, now: Double = 0) {
            guard dirty, force || rawDone || now - parsedAt >= 0.05 else { return }
            dirty = false; parsedAt = now; fresh = []
            let text = AnswerText.prepare(raw, streaming: !rawDone)
            full = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
            full.foregroundColor = Self.ink
            linked = []
            for run in full.runs {
                let isLink = run.link != nil
                linked.append(contentsOf: repeatElement(isLink, count: full[run.range].characters.count))
                if isLink {
                    full[run.range].foregroundColor = Theme.accent
                    full[run.range].underlineStyle = Text.LineStyle(pattern: .solid, color: Theme.accent.opacity(0.45))
                }
                if run.inlinePresentationIntent?.contains(.code) == true { full[run.range].foregroundColor = Self.code }
            }
            chars = Array(full.characters.indices)
            let letters = Array(full.characters)
            paras = []
            var start = 0, i = 0
            while i < letters.count {
                if letters[i] == "\n", i + 1 < letters.count, letters[i + 1] == "\n" {
                    if i > start { paras.append(start..<i) }
                    while i < letters.count, letters[i] == "\n" { i += 1 }
                    start = i
                } else { i += 1 }
            }
            if letters.count > start { paras.append(start..<letters.count) }
        }

        private func slice(_ r: Range<Int>) -> AttributedString {
            AttributedString(full[chars[r.lowerBound]..<(r.upperBound < chars.count ? chars[r.upperBound] : full.endIndex)])
        }

        func render(now: Double) -> [Piece] {
            parse(now: now)
            let dt = last == 0 ? 1 / 60 : min(0.1, now - last)
            last = now
            let total = Double(chars.count)
            // Catch up smoothly: about 70 characters a second, faster the further behind (never more than 1/3 s back).
            let behind = total - shown
            if behind > 0 { shown = min(total, shown + max(70 * dt, behind * 3 * dt)) }
            let visible = Int(shown)
            while shownAt.count < visible { shownAt.append(now) }
            if shownAt.count > chars.count { shownAt.removeLast(shownAt.count - chars.count) }
            var pieces: [Piece] = []
            for (k, r) in paras.enumerated() {
                let hidden = r.lowerBound >= visible
                if hidden || (r.upperBound <= visible && now - shownAt[r.upperBound - 1] >= Self.fade) {
                    if fresh.contains(k), let old = kept[k], old.hidden == hidden { pieces.append(Piece(id: k, text: old.text)); continue }
                    fresh.insert(k)
                    var text = slice(r)
                    if hidden { text.foregroundColor = .clear } // holds its place in the layout until its turn
                    if let old = kept[k], old.hidden == hidden, old.text == text { text = old.text } else { kept[k] = (hidden, text) }
                    pieces.append(Piece(id: k, text: text))
                    continue
                }
                // The paragraph being written. Still-fading letters are grouped by step so neighbours share one run.
                var out = slice(r)
                let at = Array(out.characters.indices), end = out.endIndex
                let upTo = Swift.min(visible, r.upperBound)
                var i = r.lowerBound
                while i < upTo {
                    let age = now - shownAt[i]
                    guard age < Self.fade else { i += 1; continue }
                    let step = Int(age / Self.fade * Double(Self.steps))
                    let isLink = i < linked.count && linked[i]
                    var j = i + 1
                    while j < upTo, Int((now - shownAt[j]) / Self.fade * Double(Self.steps)) == step, (j < linked.count && linked[j]) == isLink { j += 1 }
                    let from = i - r.lowerBound, to = j - r.lowerBound
                    out[at[from]..<(to < at.count ? at[to] : end)].foregroundColor = (isLink ? Theme.accent : Self.ink).opacity((Double(step) + 0.5) / Double(Self.steps))
                    i = j
                }
                if upTo < r.upperBound { out[at[upTo - r.lowerBound]..<end].foregroundColor = .clear }
                pieces.append(Piece(id: k, text: out))
            }
            kept = kept.filter { $0.key < paras.count }
            if visible >= chars.count, let lastShown = shownAt.last, now - lastShown > Self.fade {
                // Only when it changes: publishing "settled" again redraws this view, which lands back here, and the
                // loop pins a processor core for as long as a finished answer exists.
                if !settling { settling = true; DispatchQueue.main.async { self.settling = false; if !self.settled { self.settled = true } } }
            }
            return pieces
        }
    }
}


/// Drag files over the notch: it opens into a glowing tray that shows what you're holding, fanned like a hand of
/// cards, and breathes while you hover. Let go and the cards drop in and shrink into the notch.
struct DropZone: View {
    @ObservedObject var m: NotchModel
    @State private var breathe = false

    var body: some View {
        let files = Array(m.dropPreview.prefix(3))
        HStack(spacing: 14) {
            ZStack {
                ForEach(Array(files.enumerated()), id: \.element) { i, url in
                    let spread = Double(i) - Double(files.count - 1) / 2
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                        .frame(width: 40, height: 40)
                        .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
                        .rotationEffect(.degrees(m.swallowing ? 0 : spread * 12), anchor: .bottom)
                        .offset(x: m.swallowing ? 0 : spread * 13, y: m.swallowing ? -46 : (breathe ? -3 : 1))
                        .scaleEffect(m.swallowing ? 0.15 : 1)
                        .opacity(m.swallowing ? 0 : 1)
                        .animation(.spring(response: 0.34, dampingFraction: 0.7).delay(Double(i) * 0.04), value: m.swallowing)
                }
                if files.isEmpty {
                    Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.accent)
                }
            }
            .frame(width: 70, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(m.swallowing ? "Got it" : "Drop to give Shua").font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink)
                    .contentTransition(.opacity)
                Text(summary).font(Theme.font(11, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 64)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.accent.opacity(breathe ? 0.16 : 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.accent.opacity(breathe ? 0.75 : 0.4), style: StrokeStyle(lineWidth: 1.4, dash: [6, 5], dashPhase: breathe ? 11 : 0))
        )
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { breathe = true } }
    }

    private var summary: String {
        let kinds = m.dropPreview.map { FileKind.of($0.path, isFolder: $0.hasDirectoryPath) }
        guard let first = kinds.first else { return "Convert it, ask about it, or share it" }
        let n = kinds.count
        let same = kinds.allSatisfy { $0 == first }
        let noun: String = {
            guard same else { return n == 1 ? "file" : "files" }
            switch first {
            case .image: return n == 1 ? "image" : "images"
            case .pdf: return n == 1 ? "PDF" : "PDFs"
            case .video: return n == 1 ? "video" : "videos"
            case .audio: return n == 1 ? "audio file" : "audio files"
            case .folder: return n == 1 ? "folder" : "folders"
            default: return n == 1 ? "file" : "files"
            }
        }()
        let hint = FileActions.suggest(kinds).prefix(2).map { $0.title.lowercased() }.joined(separator: ", ")
        return "\(n) \(noun) · \(hint)…"
    }
}

/// Pops in a moment after it appears: from small and blurred to full size, with a little overshoot.
struct PopIn: ViewModifier {
    var delay: Double
    @State private var shown = false
    func body(content: Content) -> some View {
        content
            .scaleEffect(shown ? 1 : 0.55)
            .blur(radius: shown ? 0 : 6)
            .opacity(shown ? 1 : 0)
            .onAppear { withAnimation(.spring(response: 0.42, dampingFraction: 0.62).delay(delay)) { shown = true } }
    }
}

/// The foot of the talk-only notch: no field and no bar, just what Shua is doing, a small talk button, and one
/// button to the chat window for anything you'd rather type or read back.
struct NotchFooter: View {
    @ObservedObject var m: NotchModel
    static let height: CGFloat = 30
    var body: some View {
        let listening = m.activity == .listening
        let busy: Bool = { if case .thinking = m.activity { return true } else { return false } }()
        HStack(spacing: 8) {
            Button(action: m.talk) {
                Image(systemName: listening ? "waveform" : "mic.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(listening ? .black : Theme.accent)
                    .symbolEffect(.variableColor.iterative, isActive: listening)
                    .frame(width: 30, height: 30)
                    .background { if listening { Circle().fill(Theme.glow) } else { Color.clear.glassCircle(interactive: true) } }
            }
            .buttonStyle(PressStyle()).help(listening ? "Done" : "Talk (or hold ⌃⌥)")
            Group {
                if listening { Text(m.heard.isEmpty ? "Listening…" : m.heard).foregroundStyle(Theme.ink) }
                else if busy { Text("Say a change, or \"stop\"").foregroundStyle(Theme.dim) }
                else if m.activity == .speaking { Text("Talk over me to cut in").foregroundStyle(Theme.dim) }
                else { Text(m.turns.isEmpty ? "Hold ⌃⌥ and talk" : "Hold ⌃⌥ to reply").foregroundStyle(Theme.dim) }
            }
            .font(Theme.font(12, .medium)).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 6)
            if busy || m.activity == .speaking {
                Button(action: m.stop) {
                    Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.ink).frame(width: 28, height: 28).glassCircle(tint: .red, interactive: true)
                }.buttonStyle(PressStyle()).help("Stop").transition(.liquid)
            }
            Button(action: m.openChat) {
                HStack(spacing: 6) {
                    Image(systemName: "bubble.left.and.text.bubble.right.fill").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.accent)
                    Text("Chat").font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink)
                    Image(systemName: "arrow.up.right").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.dim)
                }
                .padding(.horizontal, 11).frame(height: 28).glassCapsule(tint: Theme.accent, interactive: true)
            }.buttonStyle(PressStyle()).help("Open the chat window to type, read back and do more (⌥Space)")
        }
        .padding(.horizontal, 2)
        .animation(Theme.snappy, value: busy)
    }
}

/// Auto mode's pick for an ask, as a small tag: Quick, or Deep (ordinary work shows nothing).
struct TierTag: View {
    var tier: String
    var body: some View {
        if tier == "quick" || tier == "deep" {
            Label(tier == "deep" ? "Deep" : "Quick", systemImage: tier == "deep" ? "brain" : "bolt.fill")
                .font(Theme.font(10, .semibold)).foregroundStyle(tier == "deep" ? Color.purple : Color.yellow)
                .padding(.horizontal, 6).frame(height: 17).glassCapsule(tint: tier == "deep" ? .purple : .yellow)
        }
    }
}

/// The answer's box, or none (the Chats page reads like a page, not a stack of cards).
struct ReplyBubble: ViewModifier {
    var on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if on { content.bubble(mine: false) } else { content }
    }
}

/// Finished steps as one quiet line: what Shua did, not a row of chips.
struct DoneSteps: View {
    var steps: [String]
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.accent.opacity(0.7))
            Text(steps.joined(separator: ", ")).font(Theme.font(12, .medium)).foregroundStyle(.white.opacity(0.42)).lineLimit(2)
        }
    }
}

/// Shua in the Chats page: a small still orb (the floating orb's colours) with its face. Working, a comet circles it.
struct ShuaAvatar: View {
    var size: CGFloat = 28
    var working = false
    private static let base = Color(red: 0.42, green: 0.48, blue: 0.95)
    var body: some View {
        ZStack {
            Circle().fill(AngularGradient(colors: [Self.base, Color(red: 0.36, green: 0.86, blue: 1.0), Self.base, Color(red: 0.96, green: 0.46, blue: 0.86), Self.base], center: .center))
                .rotationEffect(.degrees(-40))
                .blur(radius: size * 0.12)
            Circle().fill(RadialGradient(colors: [.clear, .black.opacity(0.5)], center: UnitPoint(x: 0.5, y: 0.35), startRadius: size * 0.12, endRadius: size * 0.62))
            ShuaFace(activity: .idle, level: 0, size: size * 0.38)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 0.7))
        .overlay { if working { WorkSpinner().padding(-4).transition(.opacity) } }
        .animation(Theme.snappy, value: working)
    }
}
