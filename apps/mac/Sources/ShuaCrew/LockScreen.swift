import AppKit
import EventKit
import IOKit.ps
import SwiftUI

/// A card on the lock screen: what's playing (with controls), your next event, and the battery.
///
/// macOS has no public API for drawing over the lock screen. Like other notch apps, this moves one small window into
/// a SkyLight space with a level above the lock screen (private API, looked up at runtime, so if a macOS update
/// removes it the card simply doesn't appear). The card is read-only apart from the music buttons: nothing on it can
/// open the Mac, reach files, or talk to Shua while you're locked.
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
        refresh()
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        let size = CGSize(width: 380, height: 150)
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + screen.frame.height * 0.5 - size.height / 2, width: size.width, height: size.height)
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
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .screenSaver
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: LockCard(model: model, notch: notch) { [weak self] command in
            Task.detached { _ = SparkHands.media(["command": command]) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.refresh() }
        })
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
    @ObservedObject var model: LockModel
    @ObservedObject var notch: NotchModel
    var media: (String) -> Void

    var body: some View {
        VStack(spacing: 12) {
            if let p = notch.playing {
                HStack(spacing: 12) {
                    Group {
                        if let art = p.art { Image(nsImage: art).resizable().aspectRatio(contentMode: .fill) }
                        else { ZStack { Theme.faint; Image(systemName: "music.note").foregroundStyle(Theme.dim) } }
                    }
                    .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.title).font(Theme.font(14, .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(p.artist).font(Theme.font(12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Control(symbol: "backward.fill", size: 14, help: "Previous") { media("previous") }
                    Control(symbol: p.playing ? "pause.fill" : "play.fill", size: 19, width: 38, help: p.playing ? "Pause" : "Play") { media("toggle") }
                    Control(symbol: "forward.fill", size: 14, help: "Next") { media("next") }
                }
            }
            HStack(spacing: 10) {
                ShuaFace(activity: .idle, level: 0, size: 15)
                if let next = model.next {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(next.title).font(Theme.font(13, .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(next.when, format: .relative(presentation: .named)).font(Theme.font(11)).foregroundStyle(.white.opacity(0.6))
                    }
                } else {
                    Text("Nothing else on your calendar today").font(Theme.font(12.5, .medium)).foregroundStyle(.white.opacity(0.75))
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
        }
        .padding(16)
        .frame(width: 380)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(.black.opacity(0.62))
                .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial))
        )
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
