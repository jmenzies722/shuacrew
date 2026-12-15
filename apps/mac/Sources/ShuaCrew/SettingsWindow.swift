import ShuaCrewCore
import AppKit
import ServiceManagement
import SwiftUI

/// ShuaCrew's settings: one dark glass window with a sidebar, opened from the notch's gear, the menu, or ⌘,.
@MainActor
final class SettingsNav: ObservableObject {
    static let shared = SettingsNav()
    @Published var page: SettingsPage = .home
    @Published var search = ""
    func matches(_ p: SettingsPage) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty || p.title.lowercased().contains(q) || p.keywords.contains(q)
    }
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    var notch: NotchModel?
    var voice: Voice?
    var lockModel = LockModel()
    var startPage: SettingsPage { get { SettingsNav.shared.page } set { SettingsNav.shared.page = newValue } }

    func show(_ page: SettingsPage? = nil) {
        if let page { startPage = page }
        if window == nil { make() }
        // A real app while its window is open: in the Dock and ⌘Tab. Back to notch-only when it closes.
        NSApp.setActivationPolicy(.regular)
        lockModel.battery = Battery.read(); lockModel.next = NextEvent.read(); lockModel.output = AudioOutputs.current()
        NSApp.activate(ignoringOtherApps: true)
        if window?.isVisible != true { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }

    /// For snapshots: a fresh window on one page, shown without taking focus from whatever you're doing.
    /// Snapshots only: open the page scrolled to its end, to see what's below the fold.
    var snapshotBottom = false

    func snapshotWindow(_ page: SettingsPage, width: CGFloat) -> Int {
        let n = snapshotWindow(page)
        if let w = window { w.setContentSize(NSSize(width: width, height: 680)); w.center() }
        return n
    }

    func snapshotWindow(_ page: SettingsPage) -> Int {
        window?.orderOut(nil); window = nil
        startPage = page
        lockModel.battery = Battery.read(); lockModel.next = NextEvent.read(); lockModel.output = AudioOutputs.current()
        make()
        window?.center()
        window?.orderFrontRegardless()
        return window?.windowNumber ?? 0
    }

    func hide() { window?.orderOut(nil); window = nil }

    private func make() {
        guard let notch else { return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        // A real window: resize it, tile it beside another app, or take it full screen (and into Split View).
        w.collectionBehavior = [.fullScreenPrimary, .fullScreenAllowsTiling]
        w.minSize = NSSize(width: 620, height: 480)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = false
        w.isReleasedWhenClosed = false
        w.backgroundColor = .clear
        w.isOpaque = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.title = "ShuaCrew"
        w.delegate = self
        w.contentView = NSHostingView(rootView: SettingsView(notch: notch, voice: voice, lock: lockModel, nav: SettingsNav.shared))
        w.setContentSize(NSSize(width: 980, height: 680))
        window = w
    }

    /// Open the app on a page and put its window somewhere: a half of the screen (the app you were in takes the
    /// other half), the whole desk, the middle, or full screen. Asked for by voice through the brain's `app` tool.
    func place(page: SettingsPage?, where spot: String) -> (ok: Bool, message: String) {
        let other = NSWorkspace.shared.frontmostApplication.flatMap { $0.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : $0.localizedName }
        show(page)
        guard let w = window, let screen = w.screen ?? NSScreen.main else { return (false, "The ShuaCrew window didn't open.") }
        let full = w.styleMask.contains(.fullScreen)
        if spot == "fullscreen" {
            if !full { w.toggleFullScreen(nil) }
            return (true, "ShuaCrew is full screen\(page.map { " on \($0.title)" } ?? ""). To share the screen with another app, hold the green button and pick a side.")
        }
        if full { w.toggleFullScreen(nil) }
        let v = screen.visibleFrame
        let half = NSSize(width: (v.width / 2).rounded(), height: v.height)
        let frame: NSRect
        switch spot {
        case "left": frame = NSRect(origin: v.origin, size: half)
        case "right": frame = NSRect(origin: CGPoint(x: v.minX + half.width, y: v.minY), size: half)
        case "fill": frame = v
        case "center": frame = NSRect(x: v.midX - 490, y: v.midY - 340, width: 980, height: 680).intersection(v)
        default: return (true, "Opened ShuaCrew\(page.map { " on \($0.title)" } ?? "").")
        }
        w.setFrame(frame, display: true, animate: !full)
        var said = "ShuaCrew is \(spot == "fill" ? "filling the screen" : spot == "center" ? "in the middle" : "on the \(spot)")\(page.map { ", on \($0.title)" } ?? "")"
        if spot == "left" || spot == "right", other != nil {
            let beside = Desk.beside(left: spot == "right")
            said += beside.ok ? ", with \(beside.message) on the other side" : " (\(beside.message))"
        }
        return (true, said + ".")
    }
}

extension SettingsPage {
    /// The pages that have to do with what was just said ("make the notch bigger" → Notch), best match first.
    static func related(to said: String) -> [SettingsPage] {
        let words = Set(said.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 4 })
        guard !words.isEmpty else { return [] }
        return allCases.filter { $0 != .home && $0 != .about }
            .map { p in (p, Set((p.keywords + " " + p.title).lowercased().split { !$0.isLetter }.map(String.init)).intersection(words).count) }
            .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
    }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case home, chats, brain, shua, senses, notch, general, permissions, knowledge, playing, lock, dock, power, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "Home"; case .chats: "Chats"; case .brain: "Brain"
        case .general: "General"; case .shua: "Shua"; case .senses: "Screen & Camera"; case .knowledge: "Mac Knowledge"
        case .notch: "Orb"; case .playing: "Now Playing"; case .lock: "Lock Screen"; case .dock: "Dock"; case .power: "Power"; case .permissions: "Permissions"; case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .home: "house.fill"; case .chats: "bubble.left.and.bubble.right.fill"; case .brain: "brain"
        case .general: "gearshape.fill"; case .shua: "sparkles"; case .senses: "eye.fill"; case .knowledge: "brain.head.profile"
        case .notch: "circle.circle.fill"; case .playing: "play.fill"; case .lock: "lock.fill"; case .dock: "dock.rectangle"; case .power: "bolt.fill"
        case .permissions: "hand.raised.fill"; case .about: "info.circle.fill"
        }
    }
    var color: Color {
        switch self {
        case .home: Color(red: 0.3, green: 0.5, blue: 1); case .chats: .green; case .brain: Color(red: 1, green: 0.4, blue: 0.62)
        case .general: .gray; case .shua: Color(red: 0.35, green: 0.55, blue: 1); case .senses: .teal; case .knowledge: .purple
        case .notch: .indigo; case .playing: .pink; case .lock: Color(white: 0.25); case .dock: .cyan; case .power: .yellow; case .permissions: .orange; case .about: .blue
        }
    }
    /// Words people search for that live on this page.
    var keywords: String {
        switch self {
        case .home: "today overview"; case .chats: "history conversations"; case .brain: "memory map knowledge graph"
        case .general: "accent colour launch login haptics speed sounds pictures images cards"; case .shua: "model opus sonnet haiku voice speech mute whisper auto talk ghost hands memory accounts claude backup touch id approve research coach"
        case .senses: "screen camera eye look to talk"; case .knowledge: "profile learn mac apps projects"; case .notch: "orb floating chat notch hover peek size look glass shadow outline glances"
        case .playing: "music player album art ears equalizer"; case .lock: "lock screen card"; case .dock: "dock apps profiles restore"
        case .power: "developer engineer effort tasks background model logs debug permissions tools latency"; case .permissions: "accessibility privacy access"; case .about: "version logs"
        }
    }
    /// One plain line under the page's title: what you'll find here.
    var blurb: String {
        switch self {
        case .home: "Today at a glance."; case .chats: "Everything you've asked Shua."; case .brain: "What Shua knows about you and this Mac."
        case .shua: "Shua's brain, voice and hands."; case .senses: "What Shua can see and hear."
        case .notch: "Where Shua lives on your screen, and how it looks."; case .general: "Startup, keys and speed."
        case .permissions: "What macOS lets Shua use."; case .knowledge: "What Shua has learned about your Mac."
        case .playing: "The music player."; case .lock: "Shua on the lock screen."; case .dock: "Your Dock, arranged by Shua."
        case .power: "Models, effort, logs and other deep settings."; case .about: "Version and logs."
        }
    }
    /// Two short lists instead of three: what you use, the settings you change, and the rest folded under More.
    var group: String {
        switch self {
        case .home, .chats, .brain: ""
        case .shua, .senses, .notch, .general, .permissions: "Settings"
        case .knowledge, .playing, .lock, .dock, .power, .about: "More"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var notch: NotchModel
    var voice: Voice?
    @ObservedObject var lock: LockModel
    @ObservedObject var nav: SettingsNav
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var memory = MemoryStore.shared
    private var page: SettingsPage { nav.page }
    @Namespace private var pill
    @State private var hovered: SettingsPage?
    /// A narrow window (half a small screen): the sidebar folds down to its icons.
    @State private var compact = false
    @AppStorage("shua.sidebarMore") private var showMore = false

    var body: some View {
        HStack(spacing: 0) {
            // Up under the title bar, so the window buttons sit inside the glass, as in Apple's own apps.
            sidebar.ignoresSafeArea(.container, edges: .top)
            if notch.guest && [.chats, .brain, .knowledge].contains(page) {
                VStack(spacing: 10) {
                    Image(systemName: "person.fill.questionmark").font(.system(size: 34, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                    Text("Guest mode is on").font(Theme.font(18, .bold))
                    Text("Chats, memory and what Shua knows about this Mac are hidden.").font(Theme.font(13)).foregroundStyle(.white.opacity(0.6))
                    Button("End guest mode") { notch.setGuest(false) }.buttonStyle(PillStyle(primary: true)).padding(.top, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if page == .chats {
                ChatsPane(notch: notch, history: ChatHistory.shared).transition(.opacity)
            } else if page == .brain {
                BrainPane(notch: notch).ignoresSafeArea(.container, edges: .top).transition(.opacity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        // Home has its own greeting for a header.
                        if page != .home {
                        HStack(spacing: 14) {
                            Tile(symbol: page.symbol, color: page.color, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(page.title).font(Theme.font(24, .bold)).contentTransition(.opacity)
                                Text(page.blurb).font(Theme.font(13)).foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        .id(page).transition(.liquid)
                        .padding(.top, 6)
                        }
                        detail.id(page).transition(.liquid)
                    }
                    .padding(.horizontal, compact ? 18 : 26).padding(.top, page == .home ? 14 : 34).padding(.bottom, 30)
                    .frame(maxWidth: 1040, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.never)
                .defaultScrollAnchor(SettingsWindow.shared.snapshotBottom ? .bottom : .top)
            }
        }
        .frame(minWidth: 620, idealWidth: 980, maxWidth: .infinity, minHeight: 480, idealHeight: 680, maxHeight: .infinity)
        .background(GeometryReader { g in Color.clear.onAppear { compact = g.size.width < 800 }.onChange(of: g.size.width) { _, w in if (w < 800) != compact { withAnimation(Theme.snappy) { compact = w < 800 } } } })
        .background(backdrop)
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
        .id(prefs.accent)
        .animation(Theme.snappy, value: page)
    }

    private var backdrop: some View { Theme.backdrop.ignoresSafeArea() }

    private var pageList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(Dictionary(grouping: SettingsPage.allCases.filter { nav.matches($0) }, by: \.group).sorted { order($0.key) < order($1.key) }), id: \.key) { group, pages in
                if !group.isEmpty && compact { Color.white.opacity(0.08).frame(height: 1).padding(.horizontal, 8).padding(.vertical, 6) }
                if group == "More" {
                    // Folded unless you open it, search, or are on one of its pages.
                    let open = showMore || !nav.search.isEmpty || pages.contains(page)
                    Button { withAnimation(Theme.snappy) { showMore.toggle() } } label: {
                        HStack(spacing: 5) {
                            if !compact { Text("More").font(Theme.font(11, .semibold)) }
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 90 : 0))
                        }
                        .foregroundStyle(.white.opacity(0.4))
                        .padding(.leading, compact ? 14 : 12).padding(.top, 12).padding(.bottom, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(pages.map(\.title).joined(separator: ", "))
                    if open { ForEach(pages) { p in pageRow(p) }.transition(.opacity) }
                } else {
                    if !group.isEmpty && !compact {
                        Text(group).font(Theme.font(11, .semibold)).foregroundStyle(.white.opacity(0.4)).padding(.leading, 12).padding(.top, 12).padding(.bottom, 3)
                    }
                    ForEach(pages) { p in pageRow(p) }
                }
            }
        }
    }

    private func pageRow(_ p: SettingsPage) -> some View {
                    Button { nav.page = p } label: {
                        HStack(spacing: 10) {
                            Tile(symbol: p.symbol, color: p.color, size: 22)
                            if !compact {
                                Text(p.title).font(Theme.font(13, .medium)).foregroundStyle(.white.opacity(page == p ? 1 : 0.8))
                                Spacer()
                            }
                        }
                        .padding(.horizontal, 8).frame(height: 32)
                        .help(p.title)
                        .background {
                            // One pane of glass that slides to the page you pick.
                            if page == p { Color.clear.glass(9, tint: p.color).matchedGeometryEffect(id: "pill", in: pill) }
                            else if hovered == p { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.05)).transition(.opacity) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .onHover { h in withAnimation(Theme.hover) { if h { hovered = p } else if hovered == p { hovered = nil } } }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Spacer().frame(height: 40)
            if !compact {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                TextField("Search", text: $nav.search).textFieldStyle(.plain).font(Theme.font(12.5))
                if !nav.search.isEmpty { Button { nav.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.4)) }.buttonStyle(.plain) }
            }
            .padding(.horizontal, 9).frame(height: 28)
            .glass(9, level: .inset)
            .padding(.horizontal, 2).padding(.bottom, 6)
            }
            // The pages scroll when the window is short, so the account row below is never cut off.
            ScrollView(.vertical, showsIndicators: false) { pageList }
            Spacer()
            HStack(spacing: 8) {
                ShuaFace(activity: notch.activity, level: notch.level, size: 18)
                if !compact { Text(notch.brainReady ? "Shua is ready" : "Shua is waking up").font(Theme.font(11.5, .medium)).foregroundStyle(.white.opacity(0.55)) }
            }
            .padding(12)
        }
        .padding(.horizontal, 10)
        .frame(width: compact ? 58 : 212)
        .modifier(FloatingSidebar())
    }

    private func order(_ g: String) -> Int { ["", "Settings", "More"].firstIndex(of: g) ?? 9 }

    @ViewBuilder private var detail: some View {
        switch page {
        case .home: HomePane(notch: notch, lock: lock, history: ChatHistory.shared, profile: MacProfile.shared)
        case .chats, .brain: EmptyView()
        case .general: general
        case .shua: shua
        case .senses: senses
        case .knowledge: KnowledgePane(profile: MacProfile.shared)
        case .notch: notchPage
        case .playing: playing
        case .lock: lockPage
        case .dock: DockPane()
        case .power: PowerPane()
        case .permissions: PermissionsPane()
        case .about: about
        }
    }

    // MARK: pages

    private var general: some View {
        VStack(alignment: .leading, spacing: 18) {
            Card {
                Row("Open at login", symbol: "power", color: .green) {
                    Toggle("", isOn: Binding(get: { SMAppService.mainApp.status == .enabled }, set: { on in
                        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                    })).labelsHidden().toggleStyle(GlassSwitch())
                }
                Row("Hold ⌃ Control + ⌥ Option to talk", symbol: "mic.fill", color: .blue) { Toggle("", isOn: $prefs.holdToTalk).labelsHidden().toggleStyle(GlassSwitch()) }
                Row("Hold right ⌥ Option to dictate anywhere", symbol: "text.cursor", color: .green) { Toggle("", isOn: $prefs.dictate).labelsHidden().toggleStyle(GlassSwitch()) }
                Row("Real pictures on cards", symbol: "photo.fill", color: .teal) {
                    Toggle("", isOn: Binding(get: { LinkPreview.enabled }, set: { UserDefaults.standard.set($0, forKey: LinkPreview.key); notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                }
                Row("⌥ Space opens Shua", symbol: "keyboard", color: .gray) { Text("Always on").font(Theme.font(12)).foregroundStyle(.white.opacity(0.5)) }
            }
            Section("Speed") { SpeedCard() }
            Section("Accent") {
                Card {
                    HStack(spacing: 14) {
                        ForEach(Prefs.Accent.allCases) { a in
                            Button { withAnimation(Theme.snappy) { prefs.accent = a } } label: {
                                VStack(spacing: 6) {
                                    Circle().fill(LinearGradient(colors: [a.colors.0, a.colors.1], startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .frame(width: 34, height: 34)
                                        .overlay(Circle().strokeBorder(.white.opacity(prefs.accent == a ? 0.95 : 0), lineWidth: 2).padding(-4))
                                        .shadow(color: a.colors.0.opacity(0.6), radius: prefs.accent == a ? 10 : 0)
                                    Text(a.name).font(Theme.font(11, .medium)).foregroundStyle(.white.opacity(prefs.accent == a ? 1 : 0.6))
                                }
                            }
                            .buttonStyle(PressStyle())
                        }
                    }
                    .padding(.vertical, 12).padding(.horizontal, 14)
                }
            }
        }
    }

    private var shua: some View {
        VStack(alignment: .leading, spacing: 18) {
            Section("Brain") {
                HStack(spacing: 10) {
                    ForEach(Prefs.Brain.allCases) { b in
                        Choice(selected: prefs.brain == b, title: b.name, note: b.note, symbol: b == .auto ? "wand.and.stars" : b == .opus ? "sparkles" : b == .sonnet ? "bolt.fill" : "hare.fill") { prefs.brain = b }
                    }
                }
            }
            Section("Voice") {
                Card {
                    Row("Natural voice", symbol: "waveform", color: .purple) {
                        Toggle("", isOn: Binding(get: { Voice.natural }, set: { Voice.natural = $0; notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("Speaking speed", symbol: "gauge.with.dots.needle.50percent", color: .teal) {
                        GlassSlider(value: $prefs.speechRate, in: 0.85...1.25).frame(width: 160)
                        Text(String(format: "%.2f×", prefs.speechRate)).font(Theme.font(11.5, .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6)).frame(width: 44)
                    }
                    Row("Mute Shua", symbol: "speaker.slash.fill", color: .gray) { Toggle("", isOn: $notch.muted).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Whisper dictation", symbol: "text.bubble.fill", color: .green) {
                        Toggle("", isOn: Binding(get: { Whisper.enabled }, set: { Whisper.enabled = $0; notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("Sounds for listening, done and errors", symbol: "waveform.badge.plus", color: .purple) {
                        Toggle("", isOn: Binding(get: { Sounds.enabled }, set: { Sounds.enabled = $0; notch.objectWillChange.send(); if $0 { Sounds.play(.done) } })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    if Sounds.enabled {
                        Row("Sound", symbol: "music.quarternote.3", color: .purple) {
                            GlassMenu(selection: Binding(get: { SparkSounds.shared.pack }, set: { SparkSounds.shared.pack = $0; notch.objectWillChange.send(); Sounds.play(.listen) }),
                                      options: EarconSynth.Pack.allCases.map { ($0, $0.rawValue.capitalized) })
                        }
                    }
                    Row("\u{201C}Hey Shua\u{201D}", symbol: "ear.fill", color: .purple) { Toggle("", isOn: $prefs.heyShua).labelsHidden().toggleStyle(GlassSwitch()) }
                        .help("Say \u{201C}Hey Shua\u{201D}, then your question. The mic stays on to listen for the name, so macOS shows its orange dot. Speech is recognised on this Mac only; nothing is recorded or sent anywhere. Off while the Mac is locked.")
                    Row("Talk over Shua to interrupt", symbol: "waveform.badge.mic", color: .pink) { Toggle("", isOn: $prefs.bargeIn).labelsHidden().toggleStyle(GlassSwitch()) }
                        .help("While Shua is answering out loud, just start talking: it stops and listens. It tells your voice from its own by the words, on this Mac only.")
                    Row("Auto-talk: keep listening after answers", symbol: "bubble.left.and.text.bubble.right.fill", color: .blue) { Toggle("", isOn: $prefs.autoTalk).labelsHidden().toggleStyle(GlassSwitch()) }
                    Note("After Shua answers out loud it listens again by itself, so you can just keep talking. Say “yes” or “no” when it asks before doing something. Five quiet seconds end the conversation.")
                    Row("Ghost hands: show where Shua clicks", symbol: "cursorarrow.motionlines", color: .purple) {
                        Toggle("", isOn: Binding(get: { GhostHands.enabled }, set: { UserDefaults.standard.set($0, forKey: GhostHands.key); notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("Your pointer stays where you left it", symbol: "cursorarrow.and.square.on.square.dashed", color: .purple) {
                        Toggle("", isOn: Binding(get: { GhostHands.keepPointer }, set: { UserDefaults.standard.set($0, forKey: GhostHands.keepKey); notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("Hand speed", symbol: "hare.fill", color: .purple) {
                        GlassSegments(selection: Binding(get: { UserDefaults.standard.string(forKey: GhostHands.speedKey) ?? "fast" }, set: { UserDefaults.standard.set($0, forKey: GhostHands.speedKey); notch.objectWillChange.send() }),
                                      options: [("fast", "Fast"), ("normal", "Normal"), ("slow", "Slow")])
                    }
                    Row("Live eyes while driving", symbol: "eye.circle.fill", color: .teal) {
                        Toggle("", isOn: Binding(get: { Driving.liveEnabled }, set: { UserDefaults.standard.set($0, forKey: Driving.liveKey); notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("Talk to Shua while it drives", symbol: "waveform.badge.mic", color: .teal) {
                        Toggle("", isOn: Binding(get: { Driving.earsEnabled }, set: { UserDefaults.standard.set($0, forKey: Driving.earsKey); notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("Numbered tags on what Shua sees", symbol: "number.square.fill", color: .teal) {
                        Toggle("", isOn: Binding(get: { SetOfMark.enabled }, set: { UserDefaults.standard.set($0, forKey: SetOfMark.key); notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row(LocalVision.installed ? "Local eyes for icons" : "Local eyes for icons (not installed)", symbol: "viewfinder.circle.fill", color: .teal) {
                        Toggle("", isOn: Binding(get: { LocalVision.enabled }, set: { on in
                            UserDefaults.standard.set(on, forKey: LocalVision.key)
                            if !on { Task { await LocalVision.shared.stop() } }
                            notch.objectWillChange.send()
                        })).labelsHidden().toggleStyle(GlassSwitch()).disabled(!LocalVision.installed)
                    }
                    Row("Guide me", detail: "Shua points at each step and you do the clicking.", symbol: "hand.point.up.left.fill", color: .teal) {
                        Toggle("", isOn: Binding(get: { Guide.on }, set: { Guide.on = $0; notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("A little orb follows Shua's hands", detail: "Shows each step beside the spot it's working on, with Stop.", symbol: "circle.circle.fill", color: .teal) {
                        Toggle("", isOn: Binding(get: { ShuaOrb.enabled }, set: { UserDefaults.standard.set($0, forKey: ShuaOrb.key); notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("Glowing screen edge while Shua drives", symbol: "rectangle.dashed", color: .teal) {
                        Toggle("", isOn: Binding(get: { Driving.hudEnabled }, set: { UserDefaults.standard.set($0, forKey: Driving.hudKey); notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Note("Say what to do and Shua does it, step by step. Move the mouse, press a key or press Esc twice to take over at once; Send, Delete, Pay and Publish always wait for your yes. Nothing Shua sees leaves this Mac except the pictures sent to Claude.")
                    Row("Look to talk", symbol: "eye.fill", color: .indigo) {
                        if LookToTalk.calibration != nil {
                            Button("Teach my look again") { notch.calibrateLook() }.buttonStyle(PillStyle(primary: false))
                        }
                        Toggle("", isOn: Binding(get: { LookToTalk.enabled }, set: { on in
                            UserDefaults.standard.set(on, forKey: LookToTalk.key)
                            if on && LookToTalk.calibration == nil { notch.calibrateLook() }
                            notch.objectWillChange.send()
                        })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Note("Glance at the notch and it starts to glow; keep looking for a moment and Shua listens. Look away before you speak and it goes back to sleep. The first time, Shua learns your look in about five seconds. Frames are read on this Mac and dropped, never saved or sent. The green camera light stays on while it watches; it switches off when the Mac is locked or asleep, and during calls.")
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    ForEach(NeuralVoice.voices, id: \.id) { v in
                        VoiceChip(name: v.name, note: v.note, selected: NeuralVoice.speaker == v.id) {
                            NeuralVoice.speaker = v.id; Voice.natural = true; notch.objectWillChange.send(); voice?.sample()
                        }
                    }
                }
            }
            Section("Speaks first") {
                Card {
                    Row("Coach: evening drill and Sunday report", symbol: "graduationcap.fill", color: .indigo) { Toggle("", isOn: $prefs.coachNudges).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Heads-up before meetings", symbol: "calendar.badge.clock", color: .red) {
                        if prefs.meetingAlerts {
                            GlassMenu(selection: $prefs.meetingLead, options: [1, 2, 5, 10, 15].map { ($0, "\($0) min") })
                        }
                        Toggle("", isOn: $prefs.meetingAlerts).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("Morning brief when you first unlock", symbol: "sun.max.fill", color: .orange) { Toggle("", isOn: $prefs.morningBrief).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Streaks and trophies", symbol: "trophy.fill", color: .yellow) {
                        Text(TrophyCase.shared.earned.isEmpty ? "None yet" : "\(TrophyCase.shared.earned.count) of \(Trophy.all.count)").font(Theme.font(11.5, .medium)).foregroundStyle(.white.opacity(0.6))
                        Toggle("", isOn: $prefs.trophies).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    .help("Days in a row with Shua and what that has earned (\(Trophy.all.map(\.title).joined(separator: ", "))). Shown on the evening card, with confetti when you earn one. Counted on this Mac only.")
                    Row("Day in review in the evening", symbol: "moon.stars.fill", color: .indigo) { Toggle("", isOn: $prefs.dayReview).labelsHidden().toggleStyle(GlassSwitch()) }
                        .help("Once after 6:30 pm: your time at the Mac today by app, how often Shua helped, and what's first tomorrow. Counted on this Mac only: app names and minutes, nothing else.")
                    Row("One useful offer when you unlock", symbol: "hand.wave.fill", color: .mint) { Toggle("", isOn: $prefs.unlockOffer).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Focus-aware: take the Focus's colour, keep nudges quiet, switch a Dock profile with its name", symbol: "moon.fill", color: .indigo) {
                        Toggle("", isOn: Binding(get: { FocusWatch.enabled }, set: { FocusWatch.enabled = $0; notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("Show downloads live in the notch", symbol: "arrow.down.circle.fill", color: .blue) {
                        Toggle("", isOn: Binding(get: { LiveDownloads.enabled }, set: { LiveDownloads.enabled = $0; notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("Clipboard history (⌃⌥V, kept in memory only)", symbol: "doc.on.clipboard", color: .indigo) {
                        Toggle("", isOn: Binding(get: { ClipHistory.enabled }, set: { ClipHistory.enabled = $0; notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Row("Peek at the time and what's next on wake", symbol: "macbook", color: .teal) { Toggle("", isOn: $prefs.peekOnWake).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Say nudges out loud", symbol: "speaker.wave.2.fill", color: .blue) { Toggle("", isOn: $prefs.speakNudges).labelsHidden().toggleStyle(GlassSwitch()) }
                    Note("Reminders (“remind me at 4 to call the bank”), meetings, finished background tasks and your morning brief appear in the notch on their own, with a chime. Shua never talks over you or a locked Mac.")
                }
            }
            Section("Memory") {
                Card {
                    Row("Learn about me as we talk", symbol: "brain.fill", color: .pink) { Toggle("", isOn: $prefs.autoLearn).labelsHidden().toggleStyle(GlassSwitch()) }
                    Note("Shua keeps lasting things you mention (people, preferences, projects, routines) and uses them in every conversation. Say “remember…” or “forget…” any time. Kept only on this Mac.")
                    MemoryList(store: memory)
                }
            }
            Section("Connections") {
                Card {
                    Row("Your Claude apps", symbol: "square.grid.2x2.fill", color: .orange) {
                        Button("Add apps") { NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/connectors")!) }.buttonStyle(PillStyle(primary: false))
                    }
                    Note("Gmail, Google Calendar, Drive, Notion, Linear, Vercel, Supabase and the other apps connected to your Claude account. Shua reads them on its own; sending, changing or deleting waits for your OK. Slack, Zapier, Calendly and Stripe start working once you sign in to them under Add apps.")
                    Row("Text Shua from iPhone, Watch and glasses", symbol: "message.fill", color: .green) {
                        if prefs.texts && !TextsAccess.granted {
                            Button("Allow") { TextsAccess.open() }.buttonStyle(PillStyle(primary: false))
                        }
                        Toggle("", isOn: $prefs.texts).labelsHidden().toggleStyle(GlassSwitch())
                    }
                    Note(TextsAccess.granted || !prefs.texts
                         ? "Text yourself in Messages (your own number) from anywhere and Shua answers in that thread, marked ◆. Works on the Watch and with glasses that read your messages aloud. Anything that sends, deletes or pays waits until you're back at the Mac."
                         : "Needs Full Disk Access so Shua can read your own Messages thread: click Allow, then turn on ShuaCrew in the list.")
                    Row("NetShua browser", symbol: "safari.fill", color: .cyan) {
                        if NetShuaLink.ready {
                            Text("Connected").font(Theme.font(12, .medium)).foregroundStyle(Theme.accent)
                        } else {
                            Button("Open NetShua") { NetShuaLink.open() }.buttonStyle(PillStyle(primary: false))
                        }
                    }
                    Note(NetShuaLink.ready
                         ? "Shua does web tasks in NetShua, signed in as you, while you watch: booking, ordering, filling in, checking accounts, testing your sites. NetShua asks you before it buys, sends or deletes."
                         : "Turn on Coding agents in NetShua once, and Shua can work on the web as you: booking, ordering, filling in, checking accounts, testing your sites.")
                }
            }
            Section("How Shua works") {
                Card {
                    Row("Second opinion on risky actions", symbol: "checkmark.shield.fill", color: .green) { Toggle("", isOn: $prefs.secondOpinion).labelsHidden().toggleStyle(GlassSwitch()) }
                        .help("Before you say yes to anything that sends, deletes or pushes, a small second model reads the action against what you asked and adds one line to the card. The card never waits for it.")
                    Row("Opinions", symbol: "quote.bubble.fill", color: .purple) {
                        GlassSegments(selection: $prefs.personality, options: [("calm", "Calm"), ("balanced", "Balanced"), ("bold", "Bold")]).frame(width: 220)
                    }
                    .help("Asked what it would pick, Shua picks one and says why. Calm mentions the runner-up; bold commits and says what it would drop.")
                    Row("Work soundtrack follows what you do", symbol: "music.note.list", color: .pink) { Toggle("", isOn: $prefs.soundtrack).labelsHidden().toggleStyle(GlassSwitch()) }
                        .help("Say \"play my work soundtrack\". Shua picks music for deep work, admin, creative work or late night, switches when your work changes for a few minutes, and pauses for meetings. It never starts music by itself.")
                    Note("Shua shows a plan before jobs of three or more steps (strike a step or stop it; untouched, it starts in 8 seconds), checks its own work at the end, and turns each no into a rule in ~/.shuacrew/lessons.json. Say \"watch me\" to teach it something by doing it once.")
                }
            }
            Section("Safety") {
                Card {
                    Row(Approval.hasTouchID ? "Approve with Touch ID" : "Approve with your password", symbol: "touchid", color: .red) { Toggle("", isOn: $prefs.touchToApprove).labelsHidden().toggleStyle(GlassSwitch()) }
                    Note("When Shua asks before sending, deleting, pushing or paying, allowing it needs your fingerprint, so nobody else at your Mac can say yes for you.")
                }
            }
            Section("Claude accounts") {
                Card {
                    Row(Accounts.main?.email ?? "Main account", symbol: "person.crop.circle.fill", color: .blue) {
                        Text("Main").font(Theme.font(12, .medium)).foregroundStyle(Theme.accent)
                    }
                    if !Accounts.backups.isEmpty {
                        ForEach(Array(Accounts.backups.enumerated()), id: \.offset) { i, backup in
                            Row(backup.email, symbol: "person.crop.circle.badge.clock", color: .gray) {
                                Text(i == 0 ? "Backup" : "Backup \(i + 1)").font(Theme.font(12, .medium)).foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        Row("Use the backups when a plan runs out", symbol: "arrow.triangle.2.circlepath", color: .green) {
                            Toggle("", isOn: Binding(get: { Accounts.useBackup }, set: { Accounts.useBackup = $0; notch.objectWillChange.send(); Prefs.shared.onBrainChange() }))
                                .labelsHidden().toggleStyle(GlassSwitch())
                        }
                        Note("When a plan runs out of usage, Shua moves to the next login in this list for five hours, carrying the conversation along, then goes back to the main one. The Nectar login comes last.")
                    }
                }
            }
            Section("Research") {
                Card {
                    Row("Looks things up before answering", symbol: "globe", color: .blue) { Text("Always").font(Theme.font(12, .medium)).foregroundStyle(Theme.accent) }
                    Note("Anything that may have changed since Shua's training (news, prices, versions, people, products) is searched on the web and read from a source first, then answered with where it came from.")
                }
            }
        }
    }

    private var senses: some View {
        VStack(alignment: .leading, spacing: 18) {
            Card {
                Row("Watch the screen", symbol: "eye.fill", color: .teal) { Toggle("", isOn: $notch.eye).labelsHidden().toggleStyle(GlassSwitch()) }
                Note("Every question comes with a picture of your screen, so “this”, “here” and “what am I looking at” just work.")
                Row("Remember what I've been doing", symbol: "clock.arrow.circlepath", color: .indigo) {
                    Toggle("", isOn: Binding(get: { Activity.enabled }, set: { UserDefaults.standard.set($0, forKey: "shua.watch"); notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                }
                Note("The apps and windows you used in the last 30 minutes, kept in memory only, sent with each question.")
                Row("Screen rewind", symbol: "gobackward.30", color: .purple) {
                    Toggle("", isOn: Binding(get: { ScreenRewind.enabled }, set: { UserDefaults.standard.set($0, forKey: "shua.rewind"); if !$0 { ScreenRewind.shared.forget() }; notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                }
                Note("Ask “what was that error ten minutes ago?”. Every 30 seconds the front window's words are read on this Mac and kept in memory for 30 minutes: no pictures, nothing saved to disk, never password managers, private windows, sign-in pages, or work apps like Outlook and Teams. Off forgets everything.")
            }
            Card {
                Row("Camera", symbol: "camera.fill", color: .green) {
                    Toggle("", isOn: Binding(get: { Camera.enabled }, set: { UserDefaults.standard.set($0, forKey: "shua.camera"); notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                }
                Note("Say “look at me”, “what am I holding” or “read this label” and Shua takes one photo with the camera to see you and the world around you. The green camera light shows while it looks; nothing is recorded or kept, and it never looks from the lock screen.")
            }
        }
    }

    private var notchPage: some View {
        VStack(alignment: .leading, spacing: 22) {
            orbHero
            Section("Orb") {
                Card {
                    Row("Stay out of the way while I work", detail: "Shua's own answers never take the keyboard from the app you're in.", symbol: "rectangle.compress.vertical", color: .green) { Toggle("", isOn: $prefs.outOfWay).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Keep it minimal when I talk", detail: "Spoken questions get spoken answers; the chat opens only when you click the orb.", symbol: "waveform", color: .blue) { Toggle("", isOn: $prefs.minimalVoice).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Expressive eyes", detail: "Sleepy at night, a smile when an answer lands, a wink when a task finishes.", symbol: "face.smiling", color: .yellow) { Toggle("", isOn: $prefs.moods).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Confetti when things finish", detail: "When a timer or a background task is done. Never during a Focus.", symbol: "party.popper.fill", color: .pink) { Toggle("", isOn: $prefs.celebrate).labelsHidden().toggleStyle(GlassSwitch()) }
                }
            }
            Section("Look") {
                HStack(spacing: 10) {
                    ForEach(Prefs.NotchLook.allCases) { look in
                        NotchLookChoice(look: look, selected: prefs.notchLook == look) { prefs.notchLook = look }
                    }
                }
            }
            Section(OrbHome.enabled ? "Notch (only used when the orb is off)" : "Notch") {
                Card {
                    Row("Size when open", symbol: "arrow.left.and.right", color: .indigo) {
                        GlassSegments(selection: $prefs.notchSize, options: Prefs.NotchSize.allCases.map { ($0, $0.name) }).frame(width: 190)
                    }
                    Row("Pinned tiles", symbol: "square.grid.2x2.fill", color: .orange) { ShelfPicker() }
                    Row("Type in the notch", symbol: "keyboard", color: .blue) { Toggle("", isOn: $prefs.notchChat).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Peek when the pointer touches the notch", symbol: "cursorarrow.motionlines", color: .indigo) { Toggle("", isOn: $prefs.hoverToPeek).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Peek delay", symbol: "timer", color: .gray) {
                        GlassSlider(value: $prefs.hoverDelay, in: 0...0.6).frame(width: 160)
                        Text("\(Int(prefs.hoverDelay * 1000)) ms").font(Theme.font(11.5, .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6)).frame(width: 50)
                    }
                    Row("Close when the pointer leaves", symbol: "arrow.down.right.and.arrow.up.left", color: .teal) { Toggle("", isOn: $prefs.autoCollapse).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Haptic tap on peek", symbol: "hand.tap.fill", color: .orange) { Toggle("", isOn: $prefs.haptics).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Soft shadow", symbol: "shadow", color: .gray) { Toggle("", isOn: $prefs.notchShadow).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Hairline edge", symbol: "square.dashed", color: .gray) { Toggle("", isOn: $prefs.notchOutline).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Pet eyes", detail: "Left alone, the eyes follow your pointer and doze off after a while.", symbol: "eyes", color: .mint) { Toggle("", isOn: $prefs.pet).labelsHidden().toggleStyle(GlassSwitch()) }
                }
                .opacity(OrbHome.enabled ? 0.55 : 1)
            }
            Section(OrbHome.enabled ? "Glances (shown in the notch, so only when the orb is off)" : "Glances") {
                Card {
                    ForEach([("glances", "Battery and headphones", "battery.75", "Battery at 20% and 10%, charging, headphone levels on connect."),
                             ("weatherEdge", "Rain before you leave", "cloud.rain.fill", "Up to an hour before your next event, if rain is likely."),
                             ("handoff", "Copied on your iPhone", "iphone", "Offers to do something with what you copied."),
                             ("meetingMode", "Meeting mode", "video.fill", "Shows the call and offers to take notes."),
                             ("browserPlaying", "YouTube in the player", "play.rectangle.fill", "Needs Allow JavaScript from Apple Events in the browser."),
                             ("focusMusic", "Music with a focus session", "headphones", "Say \"focus\": a timer starts and deep-work music plays."),
                             ("weekWrap", "Your week on Sunday", "calendar.badge.clock", "Time at the Mac, top apps, songs and your streak.")], id: \.0) { key, title, symbol, detail in
                        Row(title, detail: detail, symbol: symbol, color: .teal) {
                            Toggle("", isOn: Binding(get: { Glances.on(key) }, set: { UserDefaults.standard.set($0, forKey: "shua." + key); notch.objectWillChange.send() })).labelsHidden().toggleStyle(GlassSwitch())
                        }
                    }
                }
                .opacity(OrbHome.enabled ? 0.55 : 1)
            }
        }
    }

    /// The Orb page opens on the orb itself: a live one, the one switch that matters, and how to use it.
    private var orbHero: some View {
        HStack(spacing: 22) {
            ZStack {
                RadialGradient(colors: [Theme.accent.opacity(0.35), .clear], center: .center, startRadius: 4, endRadius: 70)
                HomeOrbView(m: notch, home: OrbHome.shared).allowsHitTesting(false).scaleEffect(1.5)
            }
            .frame(width: 120, height: 120)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Shua lives in a floating orb").font(Theme.font(17, .semibold))
                    Spacer(minLength: 12)
                    Toggle("", isOn: Binding(get: { OrbHome.enabled }, set: { UserDefaults.standard.set($0, forKey: OrbHome.key); OrbHome.shared.apply(); notch.objectWillChange.send() }))
                        .labelsHidden().toggleStyle(GlassSwitch())
                }
                Text(OrbHome.enabled
                     ? "Click the orb (or press ⌥Space) to chat, hold ⌃⌥ to talk, drag it anywhere. Nothing drops down from the notch."
                     : "Off: Shua lives in the notch. Rest the pointer on it to peek, click it to chat.")
                    .font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .glass(20)
    }

    private var playing: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let p = notch.playing {
                PlayerCard(p: p, m: notch, place: .notch)
                    .padding(20).frame(width: 440)
                    .background(LockGlass(style: .midnight, tint: p.tint, radius: 30, shadow: true))
                    .frame(maxWidth: .infinity)
            }
            Card {
                Row("Cover and bars beside the notch", symbol: "music.note", color: .pink) { Toggle("", isOn: $prefs.musicEars).labelsHidden().toggleStyle(GlassSwitch()) }
                Row("Glow in the song's colours", symbol: "paintpalette.fill", color: .purple) { Toggle("", isOn: $prefs.glowFromArtwork).labelsHidden().toggleStyle(GlassSwitch()) }
                Row("Fade music while Shua listens and talks", symbol: "speaker.wave.1.fill", color: .blue) { Toggle("", isOn: $prefs.duckMusic).labelsHidden().toggleStyle(GlassSwitch()) }
                Note("Works with Apple Music and Spotify. The speaker button switches where the sound plays: the Mac, AirPods, a display or AirPlay.")
            }
        }
    }

    private var lockPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Card {
                Row("Show on the lock screen", symbol: "lock.fill", color: .green) { Toggle("", isOn: $prefs.lockCard).labelsHidden().toggleStyle(GlassSwitch()) }
                Row("Position", symbol: "arrow.up.and.down", color: .gray) {
                    GlassSegments(selection: $prefs.lockSpot, options: Prefs.LockSpot.allCases.map { ($0, $0.name) }).frame(width: 210)
                }
                Row("Quick controls", symbol: "circle.grid.2x1.fill", color: .orange) { Toggle("", isOn: $prefs.lockControls).labelsHidden().toggleStyle(GlassSwitch()) }
                Row("Sound on lock", symbol: "speaker.wave.2.fill", color: .pink) { Toggle("", isOn: $prefs.soundOnLock).labelsHidden().toggleStyle(GlassSwitch()) }
                Row("Sound on unlock", symbol: "speaker.wave.3.fill", color: .pink) { Toggle("", isOn: $prefs.soundOnUnlock).labelsHidden().toggleStyle(GlassSwitch()) }
            }
            Section("Look") {
                HStack(spacing: 10) {
                    ForEach(Prefs.CardStyle.allCases) { s in
                        Button { withAnimation(Theme.snappy) { prefs.lockStyle = s } } label: {
                            VStack(spacing: 7) {
                                ZStack {
                                    LinearGradient(colors: [Color(red: 0.2, green: 0.3, blue: 0.75), Color(red: 0.08, green: 0.1, blue: 0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
                                    LockGlass(style: s, tint: Theme.accent, radius: 12, shadow: false).frame(width: 92, height: 34)
                                }
                                .frame(height: 64).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(prefs.lockStyle == s ? Theme.accent : .white.opacity(0.08), lineWidth: prefs.lockStyle == s ? 2 : 1))
                                Text(s.name).font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(prefs.lockStyle == s ? 1 : 0.6))
                            }
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
            Section("On the card") {
                Card {
                    Row("Now Playing", symbol: "play.fill", color: .pink) { Toggle("", isOn: $prefs.lockPlayer).labelsHidden().toggleStyle(GlassSwitch()) }
                    Row("Ask Shua", symbol: "sparkles", color: .blue) { Toggle("", isOn: $prefs.lockShua).labelsHidden().toggleStyle(GlassSwitch()) }
                }
            }
            Section("Preview") {
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.22, green: 0.32, blue: 0.80), Color(red: 0.05, green: 0.06, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    VStack(spacing: 2) {
                        Text(Date(), format: .dateTime.weekday(.wide).month().day()).font(Theme.font(13, .semibold)).foregroundStyle(.white.opacity(0.8))
                        Text(Date(), format: .dateTime.hour().minute()).font(.system(size: 54, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.9))
                    }
                    .padding(.top, 18)
                    LockCard(model: lock, notch: notch).fixedSize().scaleEffect(0.82, anchor: .top).padding(.top, 110)
                }
                .frame(height: 520)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
            }
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                ShuaFace(activity: .idle, level: 0, size: 44).frame(width: 64, height: 64).background(Circle().fill(Color.black)).overlay(Circle().strokeBorder(Theme.rim, lineWidth: 1))
                VStack(alignment: .leading, spacing: 4) {
                    Text("ShuaCrew").font(Theme.font(22, .bold))
                    Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev") · \(prefs.brain.name)").font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.6))
                }
            }
            Card {
                Row("Logs", symbol: "doc.text.fill", color: .gray) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: NSHomeDirectory() + "/.shuacrew/notch.log")]) }
                }
                Row("What Shua knows about this Mac", symbol: "brain.head.profile", color: .purple) {
                    Button("Open") { NSWorkspace.shared.open(MacProfile.file) }.disabled(!FileManager.default.fileExists(atPath: MacProfile.file.path))
                }
            }
        }
    }
}

// MARK: Mac Knowledge: the import, animated

struct KnowledgePane: View {
    @ObservedObject var profile: MacProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 22) {
                LearningOrb(progress: profile.progress, running: profile.running)
                    .frame(width: 150, height: 150)
                VStack(alignment: .leading, spacing: 8) {
                    Text(profile.running ? "Learning your Mac…" : profile.learned == nil ? "Shua doesn't know this Mac yet" : "Shua knows this Mac")
                        .font(Theme.font(18, .bold))
                        .contentTransition(.opacity)
                    Text(subtitle).font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                    Button { profile.learn() } label: {
                        Label(profile.running ? "Learning…" : profile.learned == nil ? "Learn my Mac" : "Learn again", systemImage: "arrow.triangle.2.circlepath")
                            .font(Theme.font(13, .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 16).frame(height: 34)
                            .background(Capsule().fill(Theme.glow))
                            .shadow(color: Theme.accent.opacity(0.5), radius: 10)
                    }
                    .buttonStyle(PressStyle()).disabled(profile.running)
                    .padding(.top, 4)
                }
            }
            Card {
                ForEach(profile.steps) { step in
                    HStack(spacing: 12) {
                        Tile(symbol: step.symbol, color: step.state == .done ? Theme.accent : .gray.opacity(0.6), size: 24)
                        Text(step.title).font(Theme.font(13, .medium)).foregroundStyle(.white.opacity(step.state == .waiting ? 0.5 : 1))
                        Spacer()
                        Group {
                            switch step.state {
                            case .waiting: Text(profile.running ? "Waiting" : "").foregroundStyle(.white.opacity(0.35))
                            case .working: ProgressView().controlSize(.small)
                            case .done: HStack(spacing: 6) { Text(step.found).foregroundStyle(.white.opacity(0.6)); Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
                            case .skipped: Text(step.found.isEmpty ? "Not allowed" : step.found).foregroundStyle(.orange.opacity(0.8))
                            }
                        }
                        .font(Theme.font(12, .medium))
                        .transition(.scale.combined(with: .opacity))
                    }
                    .padding(.horizontal, 14).frame(height: 40)
                    .animation(Theme.spring, value: step.state)
                    if step.id != profile.steps.last?.id { Divider().opacity(0.4).padding(.leading, 50) }
                }
            }
            Note("Everything stays on this Mac in a private file Shua reads at the start of each conversation. Calendars, reminders and contacts are included once you allow them in Permissions. Shua refreshes it every week.")
        }
    }

    private var subtitle: String {
        if profile.running { return "Reading your apps, projects, calendars, tools and settings: \(profile.facts) things so far." }
        if let d = profile.learned { return "Learned \(d.formatted(.relative(presentation: .named))). Shua starts every conversation already knowing your apps, projects, schedule and setup." }
        return "One pass over your apps, projects, calendars, contacts, tools and settings, so Shua has all the context this Mac has."
    }
}

/// The learning animation: rings turning at different speeds, a progress arc, and sparks flying in toward Shua.
struct LearningOrb: View {
    var progress: Double
    var running: Bool

    var body: some View {
        TimelineView(.animation(paused: !running)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle().fill(RadialGradient(colors: [Theme.accent.opacity(running ? 0.35 : 0.18), .clear], center: .center, startRadius: 0, endRadius: 80))
                ForEach(0..<3) { i in
                    Circle()
                        .trim(from: 0, to: 0.62 - Double(i) * 0.14)
                        .stroke(Theme.glow, style: StrokeStyle(lineWidth: 2.2 - CGFloat(i) * 0.5, lineCap: .round))
                        .frame(width: 130 - CGFloat(i) * 26, height: 130 - CGFloat(i) * 26)
                        .rotationEffect(.radians(running ? t * (0.9 + Double(i) * 0.7) * (i % 2 == 0 ? 1 : -1) : Double(i)))
                        .opacity(0.35 + Double(i) * 0.2)
                }
                Circle().trim(from: 0, to: max(progress, 0.001))
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .frame(width: 146, height: 146).rotationEffect(.degrees(-90))
                    .shadow(color: Theme.accent.opacity(0.8), radius: 8)
                    .animation(Theme.spring, value: progress)
                if running {
                    ForEach(0..<14) { k in
                        let phase = (t * 0.55 + Double(k) / 14).truncatingRemainder(dividingBy: 1)
                        let angle = Double(k) * 2.4
                        let r = 74 * (1 - phase)
                        Circle().fill(Theme.accent).frame(width: 3.5, height: 3.5)
                            .offset(x: cos(angle) * r, y: sin(angle) * r)
                            .opacity(phase < 0.85 ? phase : (1 - phase) * 5)
                    }
                }
                ShuaFace(activity: running ? .thinking("Learning") : .idle, level: 0, size: 30)
            }
        }
    }
}

// MARK: Permissions

struct PermissionsPane: View {
    @State private var states: [PermissionCenter.Kind: String] = [:]
    private let kinds: [(PermissionCenter.Kind, String, String, Color)] = [
        (.screen, "Screen Recording", "rectangle.dashed.badge.record", .teal), (.accessibility, "Accessibility", "accessibility", .blue),
        (.microphone, "Microphone", "mic.fill", .red), (.speech, "Speech Recognition", "waveform", .purple),
        (.camera, "Camera", "camera.fill", .green), (.calendars, "Calendars", "calendar", .red),
        (.reminders, "Reminders", "checklist", .orange), (.contacts, "Contacts", "person.crop.circle.fill", .brown),
        (.fullDisk, "Full Disk Access", "internaldrive.fill", .gray),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Note("Shua can only use what you allow. Each switch asks macOS once; if it was turned down before, it opens the right page of System Settings.")
            Card {
                ForEach(kinds, id: \.0) { kind, name, symbol, color in
                    Row(name, symbol: symbol, color: color) {
                        let s = states[kind] ?? "unknown"
                        if s == "granted" {
                            Label("Allowed", systemImage: "checkmark.circle.fill").font(Theme.font(12, .semibold)).foregroundStyle(.green)
                        } else if s == "relaunch" {
                            Text("Restart ShuaCrew to use").font(Theme.font(12, .medium)).foregroundStyle(.orange)
                        } else {
                            Button("Allow") { PermissionCenter.request(kind) { states[kind] = $0 } }
                        }
                    }
                }
            }
        }
        .onAppear { for (k, _, _, _) in kinds { states[k] = PermissionCenter.status(k) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            for (k, _, _, _) in kinds { states[k] = PermissionCenter.status(k) }
        }
    }
}

// MARK: building blocks

struct Tile: View {
    var symbol: String
    var color: Color
    var size: CGFloat
    /// A solid, saturated tile with a white glyph, like the icons in System Settings: the colour is the tile, lit
    /// a little from the top, with a hairline highlight. (It was black glass with a coloured glow from below, which
    /// read as muddy at sidebar size.)
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        ZStack {
            LinearGradient(colors: [Self.mix(color, .white, 0.24), color, Self.mix(color, .black, 0.2)], startPoint: .top, endPoint: .bottom)
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.22), radius: size * 0.03, y: size * 0.03)
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6))
        .shadow(color: .black.opacity(0.3), radius: size * 0.07, y: size * 0.04)
    }

    static func mix(_ a: Color, _ b: Color, _ t: CGFloat) -> Color {
        let x = NSColor(a).usingColorSpace(.sRGB) ?? .gray, y = NSColor(b).usingColorSpace(.sRGB) ?? .gray
        return Color(red: x.redComponent + (y.redComponent - x.redComponent) * t,
                     green: x.greenComponent + (y.greenComponent - x.greenComponent) * t,
                     blue: x.blueComponent + (y.blueComponent - x.blueComponent) * t)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .glass(16)
    }
}

struct Section<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.45)).padding(.leading, 4)
            content
        }
    }
}

struct Row<Trailing: View>: View {
    var title: String
    var symbol: String
    var color: Color
    /// A short second line saying what the setting does, so you don't have to hover for it.
    var detail: String?
    @ViewBuilder var trailing: Trailing
    init(_ title: String, detail: String? = nil, symbol: String, color: Color, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.detail = detail; self.symbol = symbol; self.color = color; self.trailing = trailing()
    }
    var body: some View {
        HStack(spacing: 12) {
            Tile(symbol: symbol, color: color, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.font(13, .medium)).fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 10)
            trailing
        }
        .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 48)
        .modifier(RowHover())
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.07)).frame(height: 0.5).padding(.leading, 50) }
    }
}

/// A settings row answers the pointer with the faintest lift of light, edge to edge.
struct RowHover: ViewModifier {
    @State private var hover = false
    func body(content: Content) -> some View {
        content.background(Color.white.opacity(hover ? 0.035 : 0)).onHover { hover = $0 }.animation(Theme.hover, value: hover)
    }
}

struct Note: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

struct Choice: View {
    var selected: Bool
    var title: String
    var note: String
    var symbol: String
    var action: () -> Void
    var body: some View {
        Button(action: { withAnimation(Theme.snappy) { action() } }) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(selected ? Theme.accent : .white.opacity(0.6))
                Text(title).font(Theme.font(13.5, .semibold)).foregroundStyle(.white)
                Text(note).font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .glass(16, tint: selected ? Theme.accent : nil, selected: selected, interactive: true)
        }
        .buttonStyle(PressStyle())
    }
}

struct VoiceChip: View {
    var name: String
    var note: String
    var selected: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(name).font(Theme.font(13, .semibold))
                    Spacer()
                    Image(systemName: selected ? "speaker.wave.2.fill" : "play.circle").font(.system(size: 12, weight: .semibold)).foregroundStyle(selected ? Theme.accent : .white.opacity(0.45))
                }
                Text(note).font(Theme.font(11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .glass(13, tint: selected ? Theme.accent : nil, selected: selected, interactive: true)
        }
        .buttonStyle(PressStyle()).help("Hear \(name)")
    }
}


/// The sidebar: its own pane of the same black glass, floating a few points in from the window's edges, so the
/// window buttons sit inside it and it matches every other surface (the system's glass is lighter and greyer).
struct FloatingSidebar: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.vertical, 2)
            .glass(20, level: .floating)
            .padding(8)
    }
}

/// A notch look, drawn as it is: a tiny notch hanging from the top of a wallpaper.
struct NotchLookChoice: View {
    var look: Prefs.NotchLook
    var selected: Bool
    var action: () -> Void
    var body: some View {
        Button(action: { withAnimation(Theme.snappy) { action() } }) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.62), Color(red: 0.12, green: 0.14, blue: 0.24)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Glass(frosted: true, solidTop: 0.22, look: look)
                        .clipShape(NotchShape(top: 6, bottom: 14))
                        .frame(width: 118, height: 52)
                        .overlay(alignment: .top) {
                            HStack(spacing: 4) {
                                Circle().fill(Theme.accent).frame(width: 5, height: 5)
                                Capsule().fill(.white.opacity(0.5)).frame(width: 30, height: 4)
                                Spacer()
                            }
                            .padding(.horizontal, 12).padding(.top, 6)
                        }
                        .overlay(alignment: .bottom) {
                            Capsule().fill(.white.opacity(0.10)).frame(height: 12).padding(.horizontal, 10).padding(.bottom, 8)
                        }
                }
                .frame(height: 78).frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(look.name).font(Theme.font(13, .semibold)).foregroundStyle(.white)
                    Text(look.note).font(Theme.font(11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .padding(8)
            .glass(16, tint: selected ? Theme.accent : nil, selected: selected, interactive: true)
        }
        .buttonStyle(PressStyle())
    }
}

/// What Shua remembers about you, with a way to take any of it back.
struct MemoryList: View {
    @ObservedObject var store: MemoryStore
    var body: some View {
        if store.facts.isEmpty {
            Note("Nothing yet. It fills in as you talk.")
        } else {
            ForEach(store.facts, id: \.self) { fact in
                HStack(spacing: 10) {
                    Text(fact).font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.85)).frame(maxWidth: .infinity, alignment: .leading)
                    Button { store.forget(fact) } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(.white.opacity(0.35))
                    }
                    .buttonStyle(.plain).help("Forget this")
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5).padding(.leading, 14) }
            }
            HStack {
                Spacer()
                Button("Forget everything") { store.forgetAll() }.buttonStyle(PillStyle(primary: false))
            }
            .padding(10)
        }
    }
}

/// Reading the owner's own Messages thread needs Full Disk Access.
enum TextsAccess {
    static var granted: Bool { FileHandle(forReadingAtPath: NSHomeDirectory() + "/Library/Messages/chat.db") != nil }
    static func open() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}

/// How fast Shua has been lately (the median of the last 40 of each).
struct SpeedCard: View {
    @ObservedObject private var speed = SpeedLog.shared
    var body: some View {
        Card {
            Row("Instant commands", symbol: "bolt.fill", color: .yellow) { value(speed.quick) }
            Row("Shua's first word", symbol: "text.bubble.fill", color: .blue) { value(speed.firstWord) }
            Row("Finished answer", symbol: "checkmark.circle.fill", color: .green) { value(speed.answer) }
            Row("Screen capture and send", symbol: "camera.viewfinder", color: .teal) { value(speed.traces.compactMap(\.sentMs)) }
            Row("Time inside tools", symbol: "wrench.and.screwdriver.fill", color: .orange) { value(speed.traces.filter { !$0.tools.isEmpty }.map(\.toolMs)) }
            Note("Music, volume, timers, opening apps, dark mode and the time run on the Mac itself, without asking Claude. Everything else goes to Shua's brain; the screen is captured while you're still talking, so it doesn't wait for that.")
        }
    }
    private func value(_ list: [Int]) -> some View {
        Text(list.isEmpty ? "No data yet" : SpeedLog.show(SpeedLog.median(list)) + "  ·  \(list.count) asked")
            .font(Theme.font(12, .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
    }
}

/// Your Dock, run by Shua: what's in it, saved profiles to switch between, and a way back to how it was.
struct DockPane: View {
    @State private var layout: DockLayout?
    @State private var profiles: [DockProfile] = []
    @State private var newName = ""
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let d = layout {
                Section("Now") {
                    Card {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(Array((d.apps + d.others).enumerated()), id: \.offset) { _, t in
                                    VStack(spacing: 4) {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: t.path)).resizable().frame(width: 40, height: 40)
                                        Text(t.label).font(Theme.font(10)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).frame(width: 58)
                                    }
                                }
                            }
                            .padding(14)
                        }
                        Note("Size \(d.size), \(d.position), \(d.autohide ? "hides when not in use" : "always shown"). Ask Shua to change anything: “put Xcode in my Dock”, “hide the Dock”, “clean up my Dock”.")
                    }
                }
            }
            Section("Profiles") {
                Card {
                    if profiles.isEmpty { Note("No profiles yet. Save this Dock below, or ask Shua: “make a coding Dock with Xcode, Terminal and Safari”.") }
                    ForEach(profiles, id: \.name) { p in
                        Row(p.name, symbol: "dock.rectangle", color: .cyan) {
                            Text("\(p.apps.count) apps").font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.5))
                            Button("Use") { run(["op": "apply_profile", "name": p.name]) }
                            Button(role: .destructive) { run(["op": "delete_profile", "name": p.name]) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                        }
                    }
                    Row("Save this Dock as", symbol: "square.and.arrow.down.fill", color: .blue) {
                        TextField("Coding", text: $newName).textFieldStyle(.roundedBorder).frame(width: 140)
                        Button("Save") { run(["op": "save_profile", "name": newName]); newName = "" }.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            Card {
                Row("Put back the Dock from before Shua", symbol: "arrow.uturn.backward", color: .gray) {
                    Button("Restore") {
                        let file = NSHomeDirectory() + "/.shuacrew/dock-before-shua.plist"
                        message = FileManager.default.fileExists(atPath: file) && DockControl.restore(file) ? "Your original Dock is back." : "There's no saved original Dock."
                        refresh(after: 1.2)
                    }
                }
                Note("Every change Shua makes to the Dock can be undone: say “undo that”. The Dock blinks for a second while it applies a change.")
            }
            if !message.isEmpty { Text(message).font(Theme.font(12)).foregroundStyle(.white.opacity(0.6)) }
        }
        .onAppear { refresh() }
    }

    private func run(_ a: [String: Any]) {
        message = DockControl.perform(a).message
        refresh(after: 1.2)
    }

    private func refresh(after delay: Double = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            layout = DockControl.read()
            profiles = DockControl.profiles()
        }
    }
}

/// For the engineer in you: what runs where, how fast, what Shua may do on its own, and the logs.
struct PowerPane: View {
    @ObservedObject private var prefs = Prefs.shared
    @AppStorage("shua.taskModel") private var taskModel = Prefs.Brain.opus.rawValue
    @AppStorage("shua.effort") private var effort = "low"
    @State private var log = "notch"
    @State private var lines = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Section("Models") {
                Card {
                    Row("Auto mode", symbol: "wand.and.stars", color: .purple) { Toggle("", isOn: $prefs.autoMode).labelsHidden().toggleStyle(GlassSwitch()) }
                    if prefs.autoMode {
                        Row("Deep asks use", symbol: "brain.head.profile", color: .purple) {
                            GlassMenu(selection: $prefs.deepModel, options: [("", "Chat model, thinking harder")] + Prefs.Brain.allCases.map { ($0.rawValue, $0.name) })
                        }
                    }
                    Note("Auto mode picks for each ask: quick questions answer at low effort, ordinary work uses your settings below, and hard ones (plan, compare, debug, research, long asks) think at high effort. A Quick or Deep tag shows which it chose.")
                }
                Card {
                    Row("Background tasks and builds", symbol: "hammer.fill", color: .blue) {
                        GlassMenu(selection: $taskModel, options: Prefs.Brain.allCases.map { ($0.rawValue, $0.name) })
                    }
                    Row("How hard Shua thinks in chat", symbol: "brain", color: .pink) {
                        GlassSegments(selection: $effort, options: [("low", "Low"), ("medium", "Medium"), ("high", "High")]).frame(width: 210)
                    }
                    Note("Chat uses the model picked on the Shua page. Low effort answers fastest; high thinks longer before the first word. Changes restart Shua's brain (a second or two).")
                }
                .onChange(of: taskModel) { _, _ in Prefs.shared.onBrainChange() }
                .onChange(of: effort) { _, _ in Prefs.shared.onBrainChange() }
            }
            Section("Other Claude accounts") { OtherAccountsCard() }
            Section("Speed") { SpeedCard() }
            Section("What Shua may do") {
                Card {
                    Row("On its own", symbol: "checkmark.seal.fill", color: .green) { Text("Reading, searching, music, volume, apps, files it can undo").font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.55)) }
                    Row("Asks you first", symbol: "hand.raised.fill", color: .orange) { Text("Sending, deleting, pushing, paying, texts, calls").font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.55)) }
                    Row("Never", symbol: "xmark.octagon.fill", color: .red) { Text("Terminal windows, typing card numbers, work projects").font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.55)) }
                    Note("Locked Mac: only answers, web search, timers, music and volume. Remote texts: nothing that needs a yes.")
                }
            }
            Section("Shortcuts and Focus") {
                Card {
                    ForEach([("Ask Shua anything", "shuacrew://ask?q=What%27s%20next%20today"), ("Start talking", "shuacrew://talk"), ("Switch the Dock", "shuacrew://dock?profile=Everyday")], id: \.0) { item in
                        Row(item.0, symbol: "link", color: .indigo) {
                            Text(item.1).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                            Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.1, forType: .string) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless).help("Copy")
                        }
                    }
                    Note("In Shortcuts, use Open URLs with one of these. For a Dock that follows your Focus: Shortcuts → Automation → When a Focus turns on → Open URLs → shuacrew://dock?profile=<name>.")
                    Row("Open Shortcuts", symbol: "square.stack.3d.up.fill", color: .pink) {
                        Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app")) }
                    }
                }
            }
            Section("Logs") {
                Card {
                    HStack {
                        GlassSegments(selection: $log, options: [("notch", "Notch"), ("brain", "Brain")]).frame(width: 160)
                        Spacer()
                        Button("Refresh") { load() }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: NSHomeDirectory() + "/.shuacrew/\(log).log")]) }
                    }
                    .padding(12)
                    ScrollView {
                        Text(lines.isEmpty ? "Nothing yet." : lines).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.white.opacity(0.75))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
                    }
                    .defaultScrollAnchor(.bottom)
                    .frame(height: 220)
                    .padding(.bottom, 10)
                }
                .onChange(of: log) { _, _ in load() }
            }
        }
        .onAppear { load() }
    }

    private func load() {
        let path = NSHomeDirectory() + "/.shuacrew/\(log).log"
        guard let h = FileHandle(forReadingAtPath: path) else { lines = ""; return }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 24_000 ? size - 24_000 : 0)
        let text = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
        lines = text.split(separator: "\n").suffix(80).joined(separator: "\n")
    }
}

/// Your other Claude logins and the connectors Shua can look things up in through each (read from
/// ~/.shuacrew/accounts.json, which the brain refreshes once a day). Work logins are never listed.
struct OtherAccountsCard: View {
    @ObservedObject private var prefs = Prefs.shared
    @State private var accounts: [(name: String, connectors: [String], checked: Bool)] = []
    var body: some View {
        Card {
            Row("Use their connectors", symbol: "person.2.fill", color: .teal) { Toggle("", isOn: $prefs.otherAccounts).labelsHidden().toggleStyle(GlassSwitch()) }
            if prefs.otherAccounts {
                ForEach(accounts, id: \.name) { a in
                    Row(a.name, symbol: "person.crop.circle.fill", color: .indigo) {
                        Text(a.connectors.isEmpty ? (a.checked ? "No connectors" : "Not checked yet") : a.connectors.prefix(6).joined(separator: ", ") + (a.connectors.count > 6 ? " +\(a.connectors.count - 6)" : ""))
                            .font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                }
                Note(accounts.isEmpty ? "No other accounts are signed in yet. Shua looks a minute after it starts."
                     : "Say the account: \"check my \(accounts[0].name) Notion\". Shua can look things up there, never send or change. Your work login is left out.")
            }
        }
        .onAppear(perform: load)
    }
    private func load() {
        guard let d = FileManager.default.contents(atPath: NSHomeDirectory() + "/.shuacrew/accounts.json"),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let list = o["accounts"] as? [[String: Any]] else { return }
        accounts = list.compactMap { a in (a["name"] as? String).map { ($0, a["connectors"] as? [String] ?? [], a["at"] != nil) } }
    }
}
