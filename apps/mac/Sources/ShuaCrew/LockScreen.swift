import ShuaCrewCore
import AppKit
import EventKit
import IOKit.ps
import SwiftUI

/// A card on the lock screen: what's playing (cover, scrubber, controls), Shua to talk to, your next event, the battery.
///
/// macOS has no public API for drawing over the lock screen. Like other notch apps, this moves one small window into
/// a SkyLight space with a level above the lock screen (private API, looked up at runtime, so if a macOS update
/// removes it the card simply doesn't appear). Shua listens from here, but in its locked mode: it can answer, search
/// the web, and run music and volume, nothing that reaches your files, apps, screen or messages.
@MainActor
final class LockScreen {
    private let notch: NotchModel
    private var panel: NSPanel?
    private let model = LockModel()
    private var space: UInt64 = 0
    private var observers: [Any] = []
    private var watchdog: Timer?
    static var enabled: Bool {
        get { Prefs.shared.lockCard }
        set { Prefs.shared.lockCard = newValue }
    }

    init(notch: NotchModel) { self.notch = notch }

    func start() {
        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.locked() }
        })
        observers.append(center.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.unlocked() }
        })
    }

    private func locked() {
        guard Self.enabled else { return }
        notch.locked = true
        refresh()
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        // A tall transparent canvas; the card sits at its top and grows down as Shua answers.
        let size = CGSize(width: LockCard.width + 40, height: 760)
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + screen.frame.height * Prefs.shared.lockSpot.top - size.height, width: size.width, height: size.height)
        if Prefs.shared.soundOnLock { NSSound(named: "Bottle")?.play() }
        let p = panel ?? makePanel()
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()
        if SkyLight.shared.moveAboveLockScreen(p.windowNumber, space: &space) {
            Log.line("lock card shown above the lock screen")
            // Never outstay the lock: if the unlock notice is missed, notice it ourselves.
            watchdog?.invalidate()
            watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                Task { @MainActor in if !LockScreen.sessionLocked { self?.unlocked() } }
            }
        } else {
            Log.line("lock card: SkyLight unavailable, not shown")
            p.orderOut(nil)
        }
    }

    private func unlocked() {
        notch.locked = false
        watchdog?.invalidate(); watchdog = nil
        if Prefs.shared.soundOnUnlock, panel != nil { NSSound(named: "Glass")?.play() }
        guard let p = panel else { return }
        SkyLight.shared.remove(space: &space)
        p.orderOut(nil)
        p.close()
        panel = nil // a fresh window next time: this one belonged to the lock-screen layer
        Log.line("lock card removed (unlocked)")
    }

    /// Whether the session is locked right now, asked of the window server (not inferred from notifications).
    static var sessionLocked: Bool {
        guard let info = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return info["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false // we drop our reference ourselves after close()
        p.level = .screenSaver
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: LockCard(model: model, notch: notch))
        host.sizingOptions = []
        p.contentView = host
        panel = p
        return p
    }

    private func refresh() {
        model.battery = Battery.read()
        model.next = NextEvent.read()
        model.output = AudioOutputs.current()
        model.online = !(MacProfileNet.address().isEmpty)
    }
}

@MainActor
final class LockModel: ObservableObject {
    @Published var battery: (percent: Int, charging: Bool)?
    @Published var next: (title: String, when: Date)?
    @Published var output: AudioOutputs.Device?
    @Published var online = true
}

struct LockCard: View {
    static let width: CGFloat = 420
    static let asks: [(String, String, String)] = [
        ("cloud.sun.fill", "Weather", "What's the weather here today? One sentence."),
        ("newspaper.fill", "Headlines", "What are the top two news headlines right now? One short sentence each."),
        ("play.fill", "Music", "Play something good."),
        ("timer", "10 min", "Set a 10 minute timer."),
    ]
    @ObservedObject var model: LockModel
    @ObservedObject var notch: NotchModel
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 18) {
                if prefs.lockPlayer, let p = notch.playing { PlayerCard(p: p, m: notch, place: .lock).transition(.opacity.combined(with: .scale(scale: 0.96))) }
                if prefs.lockShua { ask }
            }
            .padding(22)
            .frame(width: Self.width)
            .background(LockGlass(style: prefs.lockStyle, tint: notch.playing?.tint ?? Theme.accent))
        }
        .environment(\.colorScheme, .dark)
        .id(prefs.accent)
        .animation(Theme.spring, value: notch.turns.last?.reply)
        .animation(Theme.spring, value: notch.activity)
        .animation(Theme.spring, value: notch.playing?.title)
        .animation(Theme.spring, value: notch.timer)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 4)
    }

    /// Talk to Shua from the lock screen: what it heard, what it's doing, and its answer, right here.
    private var ask: some View {
        let turn = notch.turns.last.flatMap { $0.onLock ? $0 : nil }
        let listening = notch.activity == .listening
        let thinking: Bool = { if case .thinking = notch.activity { return true } else { return false } }()
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ShuaFace(activity: notch.activity, level: notch.level, size: 22)
                Group {
                    if listening {
                        Text(notch.heard.isEmpty ? "Listening…" : notch.heard).foregroundStyle(notch.heard.isEmpty ? .white.opacity(0.6) : .white)
                    } else if thinking {
                        Text(turn?.asked ?? "Thinking…").foregroundStyle(.white.opacity(0.75))
                    } else if let turn, !turn.reply.isEmpty {
                        Text(turn.asked).foregroundStyle(.white.opacity(0.6))
                    } else {
                        Text("Ask Shua anything").foregroundStyle(.white.opacity(0.7))
                    }
                }
                .font(Theme.font(13.5, .medium)).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 6)
                if let t = notch.timer {
                    HStack(spacing: 5) { TimerRing(timer: t, size: 12); TimerText(timer: t, size: 12) }
                        .transition(.scale.combined(with: .opacity))
                }
                Button(action: notch.talk) {
                    Image(systemName: listening ? "waveform" : "mic.fill")
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative, isActive: listening)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Theme.glow))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                        .scaleEffect(listening ? 1 + CGFloat(notch.level) * 0.18 : 1)
                }
                .buttonStyle(PressStyle()).help(listening ? "Done" : "Talk to Shua")
            }
            if let turn, !turn.reply.isEmpty {
                Text(LocalizedStringKey(AnswerText.prepare(turn.reply, streaming: !turn.done))).font(Theme.font(14)).tint(Theme.accent).foregroundStyle(.white.opacity(0.94))
                    .lineSpacing(2).lineLimit(6).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else if thinking {
                Thinking().transition(.opacity)
            }
            if let turn {
                ForEach(turn.cards) { card in
                    AnswerCardView(card: card, handlers: CardHandlers(ask: notch.askLock, timer: { s, l in notch.startTimer(s, l) }, locked: true), compact: true)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }
            }
            if !listening && !thinking && Prefs.shared.lockControls { LockControls(notch: notch).transition(.opacity) }
            if !listening && !thinking && !(notch.showLyrics && notch.playing != nil) {
                // No keyboard on the lock screen: one tap asks, and Shua answers out loud.
                HStack(spacing: 6) {
                    ForEach(LockCard.asks, id: \.1) { a in
                        Button { notch.askLock(a.2) } label: {
                            HStack(spacing: 5) {
                                Image(systemName: a.0).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent)
                                Text(a.1).font(Theme.font(11.5, .semibold)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                            }
                            .padding(.horizontal, 9).frame(height: 26)
                            .glassCapsule(interactive: true)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.leading, 12).padding(.trailing, 7).padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.11), Color.white.opacity(0.05)], startPoint: .top, endPoint: .bottom))
        )
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .overlay {
            // Listening, thinking or answering: the Apple Intelligence glow runs round the bubble.
            if listening || thinking || notch.activity == .speaking {
                AIGlow(shape: RoundedRectangle(cornerRadius: 26, style: .continuous), intensity: 1, level: CGFloat(notch.level), width: 1.8)
                    .transition(.opacity)
            }
        }
    }
}

/// The lock card's surface, in the four looks from Settings → Lock Screen.
struct LockGlass: View {
    var style: Prefs.CardStyle
    var tint: Color
    var radius: CGFloat = 34
    /// Off on the lock screen: the card sits flat on the wallpaper.
    var shadow = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            switch style {
            case .midnight:
                Color.black
            case .clear:
                if !Glass.flat { Frost(material: .hudWindow) }
                Color.black.opacity(0.32) // light enough to see the wallpaper, dark enough to read on a bright one
            case .frosted:
                if !Glass.flat { Frost(material: .hudWindow) }
                Color.white.opacity(0.10)
                RadialGradient(colors: [tint.opacity(0.22), .clear], center: .top, startRadius: 0, endRadius: 360)
            case .glass:
                if !Glass.flat { Frost(material: .hudWindow) }
                Color(red: 0.01, green: 0.02, blue: 0.06).opacity(0.62)
                RadialGradient(colors: [tint.opacity(0.32), .clear], center: .topLeading, startRadius: 0, endRadius: 340)
                RadialGradient(colors: [Theme.deep.opacity(0.26), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 300)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(style == .midnight ? AnyShapeStyle(Color.white.opacity(0.06)) : AnyShapeStyle(Theme.rim), lineWidth: 1))
        .shadow(color: .black.opacity(shadow ? 0.45 : 0), radius: 30, y: 16)
    }
}

enum Battery {
    static func read() -> (percent: Int, charging: Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let current = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return (current * 100 / max, (d[kIOPSIsChargingKey] as? Bool) ?? false)
        }
        return nil
    }
}

@MainActor
enum NextEvent {
    private static let store = EKEventStore()
    /// The next event, from memory. Asking the calendar takes 20–140 ms, and this is called from drawing code (the
    /// peek card, the lock card) and from timers on the main thread: so the answer is kept, and refreshed off the
    /// main thread when it is over 45 s old or the calendar changes. The very first call returns nil and fills it.
    static func read() -> (title: String, when: Date)? {
        lock.lock()
        let value = kept, stale = Date().timeIntervalSince(keptAt) > 45 && !loading
        if stale { loading = true }
        lock.unlock()
        if stale {
            if !watching { watching = true; NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: nil) { _ in lock.lock(); keptAt = .distantPast; lock.unlock() } }
            DispatchQueue.global(qos: .utility).async {
                let fresh = load()
                lock.lock(); kept = fresh; keptAt = Date(); loading = false; lock.unlock()
            }
        }
        if let value, value.when <= Date() { return nil }
        return value
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: (title: String, when: Date)?
    nonisolated(unsafe) private static var keptAt = Date.distantPast
    nonisolated(unsafe) private static var loading = false
    nonisolated(unsafe) private static var watching = false

    private static func load() -> (title: String, when: Date)? {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let now = Date(), end = Calendar.current.date(byAdding: .hour, value: 18, to: now)!
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { !$0.isAllDay && $0.status != .canceled && $0.startDate > now }
            .sorted { $0.startDate < $1.startDate }
        return events.first.map { ($0.title ?? "Busy", $0.startDate) }
    }
}

/// The private SkyLight calls for a window above the lock screen, looked up at runtime.
final class SkyLight {
    static let shared = SkyLight()
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SpaceSetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32
    private typealias SpaceDestroy = @convention(c) (Int32, UInt64) -> Int32
    private var main: MainConnection?, create: SpaceCreate?, level: SpaceSetLevel?, show: ShowSpaces?, add: AddWindows?
    private var hide: ShowSpaces?, destroy: SpaceDestroy?

    private init() {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else { return }
        func load<T>(_ name: String, _ type: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: type) } }
        main = load("SLSMainConnectionID", MainConnection.self)
        create = load("SLSSpaceCreate", SpaceCreate.self)
        level = load("SLSSpaceSetAbsoluteLevel", SpaceSetLevel.self)
        show = load("SLSShowSpaces", ShowSpaces.self)
        add = load("SLSSpaceAddWindowsAndRemoveFromSpaces", AddWindows.self)
        hide = load("SLSHideSpaces", ShowSpaces.self)
        destroy = load("SLSSpaceDestroy", SpaceDestroy.self)
    }

    /// Take the above-the-lock-screen layer away entirely. Hiding the window alone leaves the layer showing on the
    /// desktop after you unlock.
    func remove(space: inout UInt64) {
        guard space != 0, let main else { return }
        let cid = main()
        _ = hide?(cid, [NSNumber(value: space)] as CFArray)
        _ = destroy?(cid, space)
        space = 0
    }

    func moveAboveLockScreen(_ window: Int, space: inout UInt64) -> Bool {
        guard let main, let create, let level, let show, let add else { return false }
        let cid = main()
        if space == 0 {
            space = create(cid, 1, 0)
            guard space != 0 else { return false }
            _ = level(cid, space, Int32(UserDefaults.standard.object(forKey: "shua.lockLevel") as? Int ?? 400))
            _ = show(cid, [NSNumber(value: space)] as CFArray)
        }
        _ = add(cid, space, [NSNumber(value: window)] as CFArray, 7)
        return true
    }
}

/// Whether Wi-Fi has an address (cheap, no permission needed).
enum MacProfileNet {
    static func address() -> String {
        var addr = ""
        var ifs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifs) == 0, let first = ifs else { return "" }
        defer { freeifaddrs(ifs) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let i = p.pointee
            guard i.ifa_addr?.pointee.sa_family == UInt8(AF_INET), String(cString: i.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(i.ifa_addr, socklen_t(i.ifa_addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 { addr = String(cString: host) }
        }
        return addr
    }
}

/// Quick controls on the lock card, like the ones on an iPhone's Lock Screen: all of them run on the Mac itself
/// (no question to Shua), and none of them opens, shows or changes anything a locked Mac shouldn't.
struct LockControls: View {
    @ObservedObject var notch: NotchModel
    var body: some View {
        HStack(spacing: 8) {
            if let t = notch.timer {
                control(t.pausedLeft == nil ? "pause.fill" : "play.fill", t.pausedLeft == nil ? "Pause" : "Go on", .orange, on: t.pausedLeft != nil) { notch.pauseTimer() }
                control("plus", "1 min", .orange) { notch.adjustTimer(60) }
                control("xmark", "Stop", .orange) { notch.cancelTimer() }
            } else {
                control("timer", "Focus 25", .orange) { notch.startTimer(25 * 60, "Focus") }
                control("hourglass", "5 min", .green) { notch.startTimer(5 * 60, nil) }
            }
            control(notch.playing?.playing == true ? "pause.fill" : "play.fill", notch.playing?.playing == true ? "Pause" : "Play", .pink) { notch.media("toggle") }
            control("forward.fill", "Next", .pink) { notch.media("next") }
            control(notch.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", notch.muted ? "Voice off" : "Voice on", .blue, on: !notch.muted) { notch.muted.toggle() }
        }
        .frame(maxWidth: .infinity)
        .animation(Theme.snappy, value: notch.timer == nil)
    }

    private func control(_ symbol: String, _ name: String, _ tint: Color, on: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button { Feedback.tap(); action() } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? .white : tint)
                    .frame(width: 40, height: 40)
                    .glassCircle(tint: tint, level: on ? .floating : .raised, interactive: true)
                    .contentTransition(.symbolEffect(.replace))
                Text(name).font(Theme.font(10, .medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}
