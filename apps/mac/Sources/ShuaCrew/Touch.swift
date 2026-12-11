import AppKit
import CoreLocation
import ShuaCrewCore
import SwiftUI

/// Touch you can feel and hear: one place for the small feedback every control gives. Haptics follow
/// Settings → General → Haptics; the ticks follow Settings → Shua → Sounds, and are much quieter than Shua's cues.
@MainActor
enum Feedback {
    private static var lastTick = Date.distantPast

    /// A button went down.
    static func press() { haptic(.alignment) }
    /// A choice was made (a tile, a control): a tap you feel and a soft tick.
    static func tap() { haptic(.alignment); tick(.sent, 0.16) }
    /// Something switched on or off.
    static func toggle(_ on: Bool) { haptic(.levelChange); tick(on ? .sent : .off, 0.2) }
    /// One step while dragging (a timer, a slider): felt, and heard at most 12 times a second.
    static func detent() {
        haptic(.alignment)
        guard Date().timeIntervalSince(lastTick) > 0.08 else { return }
        lastTick = Date()
        tick(.sent, 0.1)
    }
    /// Something finished or landed.
    static func land() { haptic(.levelChange); tick(.done, 0.22) }
    /// That can't be done.
    static func refuse() { haptic(.generic); tick(.error, 0.2) }

    private static func haptic(_ p: NSHapticFeedbackManager.FeedbackPattern) {
        if Prefs.shared.haptics, ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil { NSHapticFeedbackManager.defaultPerformer.perform(p, performanceTime: .now) }
    }
    private static func tick(_ kind: EarconSynth.Kind, _ volume: Float) {
        guard Sounds.enabled, ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil else { return }
        SparkSounds.shared.play(kind, volume: volume)
    }
}

/// A small round control in glass, with the press you can feel.
struct TouchButton: View {
    var symbol: String
    var help: String
    var tint: Color? = nil
    var size: CGFloat = 26
    var action: () -> Void
    var body: some View {
        Button { Feedback.tap(); action() } label: {
            Image(systemName: symbol).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(tint ?? Theme.ink)
                .frame(width: size, height: size)
                .glassCircle(interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle()).help(help)
    }
}

/// The running timer as something you can touch: pause, a minute more or less, drag across it to set the time, stop.
struct TimerRow: View {
    var timer: LiveTimer
    var pause: () -> Void
    var adjust: (Double) -> Void
    var scrub: (Double) -> Void
    var stop: () -> Void
    @State private var dragStart: TimeInterval?
    @State private var dragLeft: TimeInterval?
    @State private var hover = false

    var body: some View {
        HStack(spacing: 9) {
            TimerRing(timer: shown, size: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(timer.label).font(Theme.font(11, .medium)).foregroundStyle(Theme.dim).lineLimit(1)
                if let dragLeft {
                    Text(LiveTimer.clock(dragLeft)).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(Theme.accent)
                        .contentTransition(.numericText())
                } else {
                    TimerText(timer: timer, size: 17)
                }
            }
            if timer.pausedLeft != nil && dragLeft == nil {
                Text("Paused").font(Theme.font(10.5, .semibold)).foregroundStyle(.orange).padding(.horizontal, 7).frame(height: 18).glassCapsule(tint: .orange)
                    .transition(.liquid)
            }
            Spacer(minLength: 4)
            if dragLeft != nil {
                Label("Drag to set", systemImage: "arrow.left.and.right").font(Theme.font(10.5, .medium)).foregroundStyle(Theme.dim).transition(.opacity)
            } else {
                HStack(spacing: 6) {
                    TouchButton(symbol: "minus", help: "A minute less") { adjust(-60) }
                    TouchButton(symbol: timer.pausedLeft == nil ? "pause.fill" : "play.fill", help: timer.pausedLeft == nil ? "Pause" : "Carry on", tint: Theme.accent, size: 30) { pause() }
                    TouchButton(symbol: "plus", help: "A minute more") { adjust(60) }
                    TouchButton(symbol: "xmark", help: "Stop the timer", size: 22) { stop() }
                }
            }
        }
        .padding(.horizontal, 10).frame(height: 46)
        .glass(13, tint: timer.pausedLeft == nil ? Theme.accent : .orange, interactive: true)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .gesture(DragGesture(minimumDistance: 8).onChanged { g in
            let start = dragStart ?? timer.left(at: Date())
            if dragStart == nil { dragStart = start }
            let now = TimerScrub.left(start: start, points: g.translation.width)
            if now != dragLeft { if dragLeft != nil { Feedback.detent() }; withAnimation(Theme.snappy) { dragLeft = now } }
        }.onEnded { _ in
            if let dragLeft { scrub(dragLeft); Feedback.land() }
            withAnimation(Theme.snappy) { dragLeft = nil }; dragStart = nil
        })
        .help("Drag sideways to set the time")
        .animation(Theme.snappy, value: timer.pausedLeft == nil)
    }

    /// While dragging, the ring shows where the timer would be.
    private var shown: LiveTimer {
        guard let dragLeft else { return timer }
        var t = timer; t.pausedLeft = dragLeft; t.total = max(timer.total, dragLeft)
        return t
    }
}

/// What the pinned tiles show, read when the peek opens (at most once a minute; the weather off the main thread).
@MainActor
final class ShelfData: ObservableObject {
    static let shared = ShelfData()
    @Published var next: (title: String, when: Date)?
    @Published var weather: (temp: Int, symbol: String)?
    @Published var today: Double = 0
    @Published var streak = 0
    private var read = Date.distantPast
    private var weatherAt = Date.distantPast

    func refresh() {
        guard Date().timeIntervalSince(read) > 20 else { return }
        read = Date()
        let n = NextEvent.read()
        if n?.when != next?.when || n?.title != next?.title { next = n }
        let t = DayLog.shared.tally.seconds.values.reduce(0, +)
        if abs(t - today) >= 60 { today = t }
        let s = TrophyCase.shared.streak
        if s != streak { streak = s }
        // Only if you've already let ShuaCrew know where you are: the tile never asks by itself.
        guard ShelfTile.parse(Prefs.shared.shelf).contains(.weather), Date().timeIntervalSince(weatherAt) > 900 else { return }
        weatherAt = Date()
        let status = CLLocationManager().authorizationStatus
        guard status == .authorizedAlways || status == .authorized else { return }
        Task { @MainActor in
            guard let here = await Location.shared.current(),
                  let url = URL(string: String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.2f&longitude=%.2f&current=temperature_2m,weather_code,is_day&timezone=auto%@",
                                               here.coordinate.latitude, here.coordinate.longitude, Locale.current.measurementSystem == .us ? "&temperature_unit=fahrenheit" : "")),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let now = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["current"] as? [String: Any],
                  let temp = (now["temperature_2m"] as? NSNumber)?.doubleValue else { return }
            let code = (now["weather_code"] as? NSNumber)?.intValue ?? 0, day = (now["is_day"] as? NSNumber)?.intValue != 0
            self.weather = (Int(temp.rounded()), Self.symbol(code, day: day))
        }
    }

    /// Open-Meteo's weather codes as SF Symbols.
    static func symbol(_ code: Int, day: Bool) -> String {
        switch code {
        case 0, 1: day ? "sun.max.fill" : "moon.stars.fill"
        case 2: day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.fill"
        }
    }
}

/// The pinned tiles: two to four things you glance at, each one a button.
struct Shelf: View {
    @ObservedObject var m: NotchModel
    @ObservedObject private var data = ShelfData.shared
    @ObservedObject private var prefs = Prefs.shared
    static let height: CGFloat = 70

    var body: some View {
        let tiles = m.shelfTiles.filter { $0 != .timer || m.timer == nil }
        HStack(spacing: 7) {
            ForEach(tiles) { t in
                let look = face(t)
                Button { Feedback.tap(); act(t) } label: {
                    HStack(spacing: 8) {
                        Tile(symbol: look.symbol, color: look.color, size: 26)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(look.value).font(Theme.font(13, .semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8).contentTransition(.numericText())
                            Text(look.label).font(Theme.font(10.5)).foregroundStyle(Theme.dim).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9).frame(maxWidth: .infinity).frame(height: 50)
                    .glass(14, tint: look.color, interactive: true)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle()).help(look.help)
            }
        }
        .onAppear { data.refresh() }
    }

    private func face(_ t: ShelfTile) -> (symbol: String, color: Color, value: String, label: String, help: String) {
        switch t {
        case .next:
            if let n = data.next { return ("calendar", .red, n.when.formatted(date: .omitted, time: .shortened), n.title, "Your day") }
            return ("calendar", .red, "Clear", "Up next", "Your day")
        case .weather:
            if let w = data.weather { return (w.symbol, .cyan, "\(w.temp)°", "Weather", "Ask Shua for the forecast") }
            return ("cloud.sun.fill", .cyan, "Ask", "Weather", "Ask Shua for the forecast")
        case .focus: return ("timer", .orange, "Focus", "25 min", "Start 25 minutes of focus")
        case .today: return ("chart.bar.fill", .indigo, data.today >= 60 ? ShelfTile.clock(seconds: data.today) : "0m", "Today", "Your time at the Mac today")
        case .streak: return ("flame.fill", .pink, data.streak == 1 ? "1 day" : "\(data.streak) days", "Streak", "Celebrate")
        case .timer: return ("hourglass", .green, "5 min", "Timer", "Start a five minute timer")
        }
    }

    private func act(_ t: ShelfTile) {
        switch t {
        case .next: m.submit("my day")
        case .weather: m.submit("What's the weather today?")
        case .focus: m.submit("focus for 25 minutes")
        case .today: m.showToday()
        case .streak: m.party()
        case .timer: m.startTimer(300, nil)
        }
    }
}

/// Settings → Notch: which tiles are pinned, four at most.
struct ShelfPicker: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        let on = ShelfTile.parse(prefs.shelf)
        HStack(spacing: 6) {
            ForEach(ShelfTile.allCases) { t in
                let picked = on.contains(t)
                Button {
                    let next = ShelfTile.toggled(t, in: on)
                    if next == on { Feedback.refuse() } else { Feedback.toggle(!picked); withAnimation(Theme.snappy) { prefs.shelf = ShelfTile.save(next) } }
                } label: {
                    Text(t.name).font(Theme.font(12, .medium)).foregroundStyle(.white.opacity(picked ? 1 : 0.6))
                        .padding(.horizontal, 10).frame(height: 26)
                        .glassCapsule(tint: picked ? Theme.accent : nil, selected: picked, interactive: true)
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}

/// The pinned tiles, built once the peek has landed (their place is kept), then faded in.
struct LateShelf: View {
    @ObservedObject var m: NotchModel
    @State private var ready = false
    var body: some View {
        ZStack {
            Color.clear
            if ready { Shelf(m: m).transition(.opacity.combined(with: .offset(y: 4))) }
        }
        .frame(height: 50)
        .task {
            try? await Task.sleep(for: .milliseconds(260))
            withAnimation(.easeOut(duration: 0.16)) { ready = true }
        }
    }
}
