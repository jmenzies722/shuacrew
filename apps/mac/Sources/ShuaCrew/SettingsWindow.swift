import AppKit
import ServiceManagement
import SwiftUI

/// ShuaCrew's settings: one dark glass window with a sidebar, opened from the notch's gear, the menu, or ⌘,.
@MainActor
final class SettingsNav: ObservableObject {
    static let shared = SettingsNav()
    @Published var page: SettingsPage = .home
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
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                         styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.backgroundColor = .clear
        w.isOpaque = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.title = "ShuaCrew"
        w.delegate = self
        w.contentView = NSHostingView(rootView: SettingsView(notch: notch, voice: voice, lock: lockModel, nav: SettingsNav.shared))
        window = w
    }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case home, chats, general, shua, senses, knowledge, notch, playing, lock, permissions, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "Home"; case .chats: "Chats"
        case .general: "General"; case .shua: "Shua"; case .senses: "Screen & Camera"; case .knowledge: "Mac Knowledge"
        case .notch: "Notch"; case .playing: "Now Playing"; case .lock: "Lock Screen"; case .permissions: "Permissions"; case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .home: "house.fill"; case .chats: "bubble.left.and.bubble.right.fill"
        case .general: "gearshape.fill"; case .shua: "sparkles"; case .senses: "eye.fill"; case .knowledge: "brain.head.profile"
        case .notch: "rectangle.topthird.inset.filled"; case .playing: "play.fill"; case .lock: "lock.fill"
        case .permissions: "hand.raised.fill"; case .about: "info.circle.fill"
        }
    }
    var color: Color {
        switch self {
        case .home: Color(red: 0.3, green: 0.5, blue: 1); case .chats: .green
        case .general: .gray; case .shua: Color(red: 0.35, green: 0.55, blue: 1); case .senses: .teal; case .knowledge: .purple
        case .notch: .indigo; case .playing: .pink; case .lock: Color(white: 0.25); case .permissions: .orange; case .about: .blue
        }
    }
    var group: String {
        switch self {
        case .home, .chats: ""; case .shua, .senses, .knowledge: "Assistant"; case .notch, .playing, .lock: "Surfaces"; case .general, .permissions, .about: "ShuaCrew"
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

    var body: some View {
        HStack(spacing: 0) {
            // Up under the title bar, so the window buttons sit inside the glass, as in Apple's own apps.
            sidebar.ignoresSafeArea(.container, edges: .top)
            if page == .chats {
                ChatsPane(notch: notch, history: ChatHistory.shared).transition(.opacity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 10) {
                            Tile(symbol: page.symbol, color: page.color, size: 26)
                            Text(page.title).font(Theme.font(20, .bold))
                        }
                        .padding(.top, 6)
                        detail.id(page).transition(.opacity.combined(with: .offset(y: 8)))
                    }
                    .padding(.horizontal, 26).padding(.top, 34).padding(.bottom, 30)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                .defaultScrollAnchor(SettingsWindow.shared.snapshotBottom ? .bottom : .top)
            }
        }
        .frame(width: 820, height: 600)
        .background(backdrop)
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
        .id(prefs.accent)
        .animation(Theme.snappy, value: page)
    }

    private var backdrop: some View {
        ZStack {
            Frost(material: .hudWindow)
            Color(red: 0.02, green: 0.03, blue: 0.07).opacity(0.72)
            RadialGradient(colors: [Theme.accent.opacity(0.16), .clear], center: .topLeading, startRadius: 0, endRadius: 560)
        }
        .ignoresSafeArea()
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Spacer().frame(height: 44)
            ForEach(Array(Dictionary(grouping: SettingsPage.allCases, by: \.group).sorted { order($0.key) < order($1.key) }), id: \.key) { group, pages in
                if !group.isEmpty {
                    Text(group).font(Theme.font(11, .semibold)).foregroundStyle(.white.opacity(0.4)).padding(.leading, 12).padding(.top, 12).padding(.bottom, 3)
                }
                ForEach(pages) { p in
                    Button { nav.page = p } label: {
                        HStack(spacing: 10) {
                            Tile(symbol: p.symbol, color: p.color, size: 22)
                            Text(p.title).font(Theme.font(13, .medium)).foregroundStyle(.white.opacity(page == p ? 1 : 0.8))
                            Spacer()
                        }
                        .padding(.horizontal, 8).frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(page == p ? Color.white.opacity(0.11) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
            HStack(spacing: 8) {
                ShuaFace(activity: notch.activity, level: notch.level, size: 18)
                Text(notch.brainReady ? "Shua is ready" : "Shua is waking up").font(Theme.font(11.5, .medium)).foregroundStyle(.white.opacity(0.55))
            }
            .padding(12)
        }
        .padding(.horizontal, 10)
        .frame(width: 212)
        .modifier(FloatingSidebar())
    }

    private func order(_ g: String) -> Int { ["", "Assistant", "Surfaces", "ShuaCrew"].firstIndex(of: g) ?? 9 }

    @ViewBuilder private var detail: some View {
        switch page {
        case .home: HomePane(notch: notch, lock: lock, history: ChatHistory.shared, profile: MacProfile.shared)
        case .chats: EmptyView()
        case .general: general
        case .shua: shua
        case .senses: senses
        case .knowledge: KnowledgePane(profile: MacProfile.shared)
        case .notch: notchPage
        case .playing: playing
        case .lock: lockPage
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
                    })).labelsHidden().toggleStyle(.switch)
                }
                Row("Hold ⌃ Control + ⌥ Option to talk", symbol: "mic.fill", color: .blue) { Toggle("", isOn: $prefs.holdToTalk).labelsHidden().toggleStyle(.switch) }
                Row("Hold right ⌥ Option to dictate anywhere", symbol: "text.cursor", color: .green) { Toggle("", isOn: $prefs.dictate).labelsHidden().toggleStyle(.switch) }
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
                        Choice(selected: prefs.brain == b, title: b.name, note: b.note, symbol: b == .opus ? "sparkles" : b == .sonnet ? "bolt.fill" : "hare.fill") { prefs.brain = b }
                    }
                }
            }
            Section("Voice") {
                Card {
                    Row("Natural voice", symbol: "waveform", color: .purple) {
                        Toggle("", isOn: Binding(get: { Voice.natural }, set: { Voice.natural = $0; notch.objectWillChange.send() })).labelsHidden().toggleStyle(.switch)
                    }
                    Row("Speaking speed", symbol: "gauge.with.dots.needle.50percent", color: .teal) {
                        Slider(value: $prefs.speechRate, in: 0.85...1.25).frame(width: 160)
                        Text(String(format: "%.2f×", prefs.speechRate)).font(Theme.font(11.5, .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6)).frame(width: 44)
                    }
                    Row("Mute Shua", symbol: "speaker.slash.fill", color: .gray) { Toggle("", isOn: $notch.muted).labelsHidden().toggleStyle(.switch) }
                    Row("Whisper dictation", symbol: "text.bubble.fill", color: .green) {
                        Toggle("", isOn: Binding(get: { Whisper.enabled }, set: { Whisper.enabled = $0; notch.objectWillChange.send() })).labelsHidden().toggleStyle(.switch)
                    }
                    Row("Auto-talk: keep listening after answers", symbol: "bubble.left.and.text.bubble.right.fill", color: .blue) { Toggle("", isOn: $prefs.autoTalk).labelsHidden().toggleStyle(.switch) }
                    Note("After Shua answers out loud it listens again by itself, so you can just keep talking. Say “yes” or “no” when it asks before doing something. Five quiet seconds end the conversation.")
                    Row("Ghost hands: show where Shua clicks", symbol: "cursorarrow.motionlines", color: .purple) {
                        Toggle("", isOn: Binding(get: { GhostHands.enabled }, set: { UserDefaults.standard.set($0, forKey: GhostHands.key); notch.objectWillChange.send() })).labelsHidden().toggleStyle(.switch)
                    }
                    Note("A glowing ring glides to each spot before Shua clicks, scrolls or types. Move the mouse or press a key and you're back in control: Shua stops at once. Say “undo that” to reverse Shua's last change: a file it wrote, the volume, an app it opened, dark mode or text it typed.")
                    Row("Look to talk", symbol: "eye.fill", color: .indigo) {
                        if LookToTalk.calibration != nil {
                            Button("Teach my look again") { notch.calibrateLook() }.buttonStyle(PillStyle(primary: false))
                        }
                        Toggle("", isOn: Binding(get: { LookToTalk.enabled }, set: { on in
                            UserDefaults.standard.set(on, forKey: LookToTalk.key)
                            if on && LookToTalk.calibration == nil { notch.calibrateLook() }
                            notch.objectWillChange.send()
                        })).labelsHidden().toggleStyle(.switch)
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
                    Row("Heads-up before meetings", symbol: "calendar.badge.clock", color: .red) {
                        if prefs.meetingAlerts {
                            Picker("", selection: $prefs.meetingLead) { ForEach([1, 2, 5, 10, 15], id: \.self) { Text("\($0) min").tag($0) } }.labelsHidden().frame(width: 90)
                        }
                        Toggle("", isOn: $prefs.meetingAlerts).labelsHidden().toggleStyle(.switch)
                    }
                    Row("Morning brief when you first unlock", symbol: "sun.max.fill", color: .orange) { Toggle("", isOn: $prefs.morningBrief).labelsHidden().toggleStyle(.switch) }
                    Row("Say nudges out loud", symbol: "speaker.wave.2.fill", color: .blue) { Toggle("", isOn: $prefs.speakNudges).labelsHidden().toggleStyle(.switch) }
                    Note("Reminders (“remind me at 4 to call the bank”), meetings, finished background tasks and your morning brief appear in the notch on their own, with a chime. Shua never talks over you or a locked Mac.")
                }
            }
            Section("Memory") {
                Card {
                    Row("Learn about me as we talk", symbol: "brain.fill", color: .pink) { Toggle("", isOn: $prefs.autoLearn).labelsHidden().toggleStyle(.switch) }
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
                        Toggle("", isOn: $prefs.texts).labelsHidden().toggleStyle(.switch)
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
            Section("Safety") {
                Card {
                    Row(Approval.hasTouchID ? "Approve with Touch ID" : "Approve with your password", symbol: "touchid", color: .red) { Toggle("", isOn: $prefs.touchToApprove).labelsHidden().toggleStyle(.switch) }
                    Note("When Shua asks before sending, deleting, pushing or paying, allowing it needs your fingerprint, so nobody else at your Mac can say yes for you.")
                }
            }
            Section("Claude accounts") {
                Card {
                    Row(Accounts.main?.email ?? "Main account", symbol: "person.crop.circle.fill", color: .blue) {
                        Text("Main").font(Theme.font(12, .medium)).foregroundStyle(Theme.accent)
                    }
                    if let backup = Accounts.backup {
                        Row(backup.email, symbol: "person.crop.circle.badge.clock", color: .gray) {
                            Toggle("", isOn: Binding(get: { Accounts.useBackup }, set: { Accounts.useBackup = $0; notch.objectWillChange.send(); Prefs.shared.onBrainChange() }))
                                .labelsHidden().toggleStyle(.switch)
                        }
                        Note("Backup: when the main plan runs out of usage, Shua moves to this login for five hours, then goes back. Your work login is never used.")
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
                Row("Watch the screen", symbol: "eye.fill", color: .teal) { Toggle("", isOn: $notch.eye).labelsHidden().toggleStyle(.switch) }
                Note("Every question comes with a picture of your screen, so “this”, “here” and “what am I looking at” just work.")
                Row("Remember what I've been doing", symbol: "clock.arrow.circlepath", color: .indigo) {
                    Toggle("", isOn: Binding(get: { Activity.enabled }, set: { UserDefaults.standard.set($0, forKey: "shua.watch"); notch.objectWillChange.send() })).labelsHidden().toggleStyle(.switch)
                }
                Note("The apps and windows you used in the last 30 minutes, kept in memory only, sent with each question.")
            }
            Card {
                Row("Camera", symbol: "camera.fill", color: .green) {
                    Toggle("", isOn: Binding(get: { Camera.enabled }, set: { UserDefaults.standard.set($0, forKey: "shua.camera"); notch.objectWillChange.send() })).labelsHidden().toggleStyle(.switch)
                }
                Note("Say “look at me”, “what am I holding” or “read this label” and Shua takes one photo with the camera to see you and the world around you. The green camera light shows while it looks; nothing is recorded or kept, and it never looks from the lock screen.")
            }
        }
    }

    private var notchPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Section("Look") {
                HStack(spacing: 10) {
                    ForEach(Prefs.NotchLook.allCases) { look in
                        NotchLookChoice(look: look, selected: prefs.notchLook == look) { prefs.notchLook = look }
                    }
                }
            }
            Card {
                Row("Size when open", symbol: "arrow.left.and.right", color: .indigo) {
                    Picker("", selection: $prefs.notchSize) { ForEach(Prefs.NotchSize.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented).frame(width: 180).labelsHidden()
                }
                Row("Soft shadow", symbol: "shadow", color: .gray) { Toggle("", isOn: $prefs.notchShadow).labelsHidden().toggleStyle(.switch) }
                Row("Hairline edge", symbol: "square.dashed", color: .gray) { Toggle("", isOn: $prefs.notchOutline).labelsHidden().toggleStyle(.switch) }
            }
            Card {
                Row("Peek when the pointer touches the notch", symbol: "cursorarrow.motionlines", color: .indigo) { Toggle("", isOn: $prefs.hoverToPeek).labelsHidden().toggleStyle(.switch) }
                Row("Peek delay", symbol: "timer", color: .gray) {
                    Slider(value: $prefs.hoverDelay, in: 0...0.6).frame(width: 160)
                    Text("\(Int(prefs.hoverDelay * 1000)) ms").font(Theme.font(11.5, .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6)).frame(width: 50)
                }
                Row("Haptic tap on peek", symbol: "hand.tap.fill", color: .orange) { Toggle("", isOn: $prefs.haptics).labelsHidden().toggleStyle(.switch) }
                Row("Close when the pointer leaves", symbol: "arrow.down.right.and.arrow.up.left", color: .teal) { Toggle("", isOn: $prefs.autoCollapse).labelsHidden().toggleStyle(.switch) }
            }
        }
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
                Row("Cover and bars beside the notch", symbol: "music.note", color: .pink) { Toggle("", isOn: $prefs.musicEars).labelsHidden().toggleStyle(.switch) }
                Row("Glow in the song's colours", symbol: "paintpalette.fill", color: .purple) { Toggle("", isOn: $prefs.glowFromArtwork).labelsHidden().toggleStyle(.switch) }
                Row("Fade music while Shua listens and talks", symbol: "speaker.wave.1.fill", color: .blue) { Toggle("", isOn: $prefs.duckMusic).labelsHidden().toggleStyle(.switch) }
                Note("Works with Apple Music and Spotify. The speaker button switches where the sound plays: the Mac, AirPods, a display or AirPlay.")
            }
        }
    }

    private var lockPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Card {
                Row("Show on the lock screen", symbol: "lock.fill", color: .green) { Toggle("", isOn: $prefs.lockCard).labelsHidden().toggleStyle(.switch) }
                Row("Position", symbol: "arrow.up.and.down", color: .gray) {
                    Picker("", selection: $prefs.lockSpot) { ForEach(Prefs.LockSpot.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented).frame(width: 200).labelsHidden()
                }
                Row("Sound on lock", symbol: "speaker.wave.2.fill", color: .pink) { Toggle("", isOn: $prefs.soundOnLock).labelsHidden().toggleStyle(.switch) }
                Row("Sound on unlock", symbol: "speaker.wave.3.fill", color: .pink) { Toggle("", isOn: $prefs.soundOnUnlock).labelsHidden().toggleStyle(.switch) }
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
                    Row("Now Playing", symbol: "play.fill", color: .pink) { Toggle("", isOn: $prefs.lockPlayer).labelsHidden().toggleStyle(.switch) }
                    Row("Ask Shua", symbol: "sparkles", color: .blue) { Toggle("", isOn: $prefs.lockShua).labelsHidden().toggleStyle(.switch) }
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
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(LinearGradient(colors: [color.opacity(0.95), color.opacity(0.7)], startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 0.5))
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
    @ViewBuilder var trailing: Trailing
    init(_ title: String, symbol: String, color: Color, @ViewBuilder trailing: () -> Trailing) {
        self.title = title; self.symbol = symbol; self.color = color; self.trailing = trailing()
    }
    var body: some View {
        HStack(spacing: 12) {
            Tile(symbol: symbol, color: color, size: 24)
            Text(title).font(Theme.font(13, .medium))
            Spacer(minLength: 10)
            trailing
        }
        .padding(.horizontal, 14).frame(minHeight: 46)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5).padding(.leading, 50) }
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
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(selected ? 0.10 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Theme.accent : .white.opacity(0.07), lineWidth: selected ? 1.5 : 1))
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
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(selected ? 0.10 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Theme.accent : .white.opacity(0.07), lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(PressStyle()).help("Hear \(name)")
    }
}


/// The sidebar as Apple draws it since macOS 26: a Liquid Glass panel floating a few points in from the window's edges,
/// above the content. Earlier systems get the behind-window vibrancy that was there before.
struct FloatingSidebar: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .padding(.vertical, 2)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(8)
        } else {
            content.background(Color.black.opacity(0.18))
        }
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
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(selected ? 0.10 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2))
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
            Note("Music, volume, timers, opening apps, dark mode and the time run on the Mac itself, without asking Claude. Everything else goes to Shua's brain; the screen is captured while you're still talking, so it doesn't wait for that.")
        }
    }
    private func value(_ list: [Int]) -> some View {
        Text(list.isEmpty ? "No data yet" : SpeedLog.show(SpeedLog.median(list)) + "  ·  \(list.count) asked")
            .font(Theme.font(12, .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
    }
}
