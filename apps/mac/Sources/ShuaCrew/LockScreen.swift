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
        let size = CGSize(width: LockCard.width + 40, height: 520)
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
    @ObservedObject var model: LockModel
    @ObservedObject var notch: NotchModel
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 18) {
                if prefs.lockPlayer, let p = notch.playing { PlayerCard(p: p, m: notch, place: .lock).transition(.opacity.combined(with: .scale(scale: 0.96))) }
                if prefs.lockShua { ask }
            }
            .padding(.horizontal, 22).padding(.top, 22).padding(.bottom, widgets.isEmpty ? 22 : 18)
            .frame(width: Self.width)
            .background(LockGlass(style: prefs.lockStyle, tint: notch.playing?.tint ?? Theme.accent))
            if !widgets.isEmpty {
                HStack(spacing: 8) { ForEach(widgets, id: \.self) { widget($0) } }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .environment(\.colorScheme, .dark)
        .id(prefs.accent)
        .animation(Theme.spring, value: notch.turns.last?.reply)
        .animation(Theme.spring, value: notch.activity)
        .animation(Theme.spring, value: notch.playing?.title)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 4)
    }

    private var widgets: [String] {
        var w: [String] = []
        if prefs.lockCalendar { w.append("calendar") }
        if prefs.lockOutput { w.append("output") }
        if prefs.lockWiFi { w.append("wifi") }
        if prefs.lockBattery, model.battery != nil { w.append("battery") }
        return w
    }

    @ViewBuilder private func widget(_ kind: String) -> some View {
        HStack(spacing: 7) {
            switch kind {
            case "calendar":
                Image(systemName: "calendar").foregroundStyle(Theme.accent)
                if let next = model.next {
                    Text(next.title).foregroundStyle(.white).lineLimit(1)
                    Text(next.when, format: .relative(presentation: .named)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                } else {
                    Text("Nothing else today").foregroundStyle(.white.opacity(0.75))
                }
            case "output":
                Image(systemName: model.output?.symbol ?? "speaker.wave.2").foregroundStyle(Theme.accent)
                Text(model.output?.name ?? "Speakers").foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            case "wifi":
                Image(systemName: model.online ? "wifi" : "wifi.slash").foregroundStyle(model.online ? Theme.accent : .orange)
                Text(model.online ? "Online" : "Offline").foregroundStyle(.white.opacity(0.85))
            default:
                if let b = model.battery {
                    Image(systemName: b.charging ? "battery.100percent.bolt" : b.percent > 60 ? "battery.75percent" : b.percent > 25 ? "battery.50percent" : "battery.25percent")
                        .foregroundStyle(b.percent <= 20 && !b.charging ? Color.orange : b.charging ? Color.green : Theme.accent)
                    Text("\(b.percent)%").monospacedDigit().foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .font(Theme.font(12, .semibold))
        .padding(.horizontal, 12).frame(height: 32)
        .background(LockGlass(style: prefs.lockStyle, tint: Theme.accent, radius: 16, shadow: false))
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
                Button(action: notch.talk) {
                    Image(systemName: listening ? "waveform" : "mic.fill")
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative, isActive: listening)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Theme.glow))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                        .shadow(color: Theme.accent.opacity(0.6), radius: listening ? 14 : 8)
                        .scaleEffect(listening ? 1 + CGFloat(notch.level) * 0.18 : 1)
                }
                .buttonStyle(PressStyle()).help(listening ? "Done" : "Talk to Shua")
            }
            if let turn, !turn.reply.isEmpty {
                Text(LocalizedStringKey(turn.reply)).font(Theme.font(14)).foregroundStyle(.white.opacity(0.94))
                    .lineSpacing(2).lineLimit(6).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else if thinking {
                Thinking().transition(.opacity)
            }
        }
        .padding(.leading, 12).padding(.trailing, 7).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }
}

/// The lock card's surface, in the four looks from Settings → Lock Screen.
struct LockGlass: View {
    var style: Prefs.CardStyle
    var tint: Color
    var radius: CGFloat = 34
    var shadow = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            switch style {
            case .midnight:
                Color.black
            case .clear:
                if !Glass.flat { Frost(material: .hudWindow) }
                Color.black.opacity(0.18)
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
    static func read() -> (title: String, when: Date)? {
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
