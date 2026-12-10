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
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "shua.lockCard") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "shua.lockCard") }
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
        let size = CGSize(width: LockCard.width + 40, height: 440)
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + screen.frame.height * 0.66 - size.height, width: size.width, height: size.height)
        let p = panel ?? makePanel()
        p.setFrame(frame, display: true)
        p.orderFrontRegardless()
        if SkyLight.shared.moveAboveLockScreen(p.windowNumber, space: &space) {
            Log.line("lock card shown above the lock screen")
        } else {
            Log.line("lock card: SkyLight unavailable, not shown")
            p.orderOut(nil)
        }
    }

    private func unlocked() {
        notch.locked = false
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
    }
}

@MainActor
final class LockModel: ObservableObject {
    @Published var battery: (percent: Int, charging: Bool)?
    @Published var next: (title: String, when: Date)?
}

struct LockCard: View {
    static let width: CGFloat = 400
    @ObservedObject var model: LockModel
    @ObservedObject var notch: NotchModel

    var body: some View {
        VStack(spacing: 16) {
            if let p = notch.playing { player(p) }
            ask
            footer
        }
        .padding(20)
        .frame(width: Self.width)
        .background(glass)
        .environment(\.colorScheme, .dark)
        .animation(Theme.spring, value: notch.turns.last?.reply)
        .animation(Theme.spring, value: notch.activity)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 4)
    }

    private var glass: some View {
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        return ZStack {
            Frost(material: .hudWindow)
            Color(red: 0.01, green: 0.02, blue: 0.06).opacity(0.62)
            RadialGradient(colors: [(notch.playing?.tint ?? Theme.accent).opacity(0.30), .clear], center: .topLeading, startRadius: 0, endRadius: 320)
            RadialGradient(colors: [Theme.deep.opacity(0.28), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 300)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.rim, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
    }

    private func player(_ p: NotchModel.Playing) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                CoverArt(image: p.art, size: 68, radius: 15)
                    .shadow(color: p.tint.opacity(0.55), radius: 16, y: 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.title).font(Theme.font(16, .semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(p.artist).font(Theme.font(13, .medium)).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                    Label(p.app, systemImage: p.app == "Spotify" ? "dot.radiowaves.left.and.right" : "music.note")
                        .font(Theme.font(10.5, .semibold)).foregroundStyle(p.tint.opacity(0.9))
                }
                Spacer(minLength: 0)
                if p.app == "Music" {
                    Control(symbol: notch.loved ? "heart.fill" : "heart", size: 15, tint: notch.loved ? p.tint : .white.opacity(0.6), help: "Favourite") { notch.media("love") }
                }
            }
            Scrubber(p: p, seek: notch.seek)
            HStack(spacing: 30) {
                Control(symbol: "backward.fill", size: 18, width: 40, help: "Previous") { notch.media("previous") }
                Button { notch.media("toggle") } label: {
                    Image(systemName: p.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                        .overlay(Circle().strokeBorder(Theme.rim, lineWidth: 1))
                }
                .buttonStyle(PressStyle())
                Control(symbol: "forward.fill", size: 18, width: 40, help: "Next") { notch.media("next") }
            }
        }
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
                        .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative, isActive: listening)
                        .frame(width: 42, height: 42)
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
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent)
            if let next = model.next {
                Text(next.title).font(Theme.font(12, .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(next.when, format: .relative(presentation: .named)).font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.6))
            } else {
                Text("Nothing else today").font(Theme.font(12, .medium)).foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 0)
            if let b = model.battery {
                HStack(spacing: 4) {
                    Image(systemName: b.charging ? "battery.100percent.bolt" : b.percent > 60 ? "battery.75percent" : b.percent > 25 ? "battery.50percent" : "battery.25percent")
                    Text("\(b.percent)%").monospacedDigit()
                }
                .font(Theme.font(12, .medium)).foregroundStyle(b.percent <= 20 && !b.charging ? Color.orange : .white.opacity(0.8))
            }
        }
        .padding(.horizontal, 4)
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
    private var main: MainConnection?, create: SpaceCreate?, level: SpaceSetLevel?, show: ShowSpaces?, add: AddWindows?

    private init() {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY) else { return }
        func load<T>(_ name: String, _ type: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: type) } }
        main = load("SLSMainConnectionID", MainConnection.self)
        create = load("SLSSpaceCreate", SpaceCreate.self)
        level = load("SLSSpaceSetAbsoluteLevel", SpaceSetLevel.self)
        show = load("SLSShowSpaces", ShowSpaces.self)
        add = load("SLSSpaceAddWindowsAndRemoveFromSpaces", AddWindows.self)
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
