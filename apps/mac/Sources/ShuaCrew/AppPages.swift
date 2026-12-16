import AppKit
import EventKit
import ShuaCrewCore
import SwiftUI

// MARK: Chats: every conversation with Shua, searchable, and a place to keep talking

struct ChatsPane: View {
    @ObservedObject var notch: NotchModel
    @ObservedObject var history: ChatHistory
    @State private var query = ""
    @State private var searching = false
    @State private var input = ""
    @FocusState private var typing: Bool
    @FocusState private var finding: Bool

    /// The reading column: the same width the notch gives an answer, so a line reads the same in both places.
    static let column: CGFloat = 720

    /// The latest exchange is drawn by the notch's own view, live: steps, sources, a plan, a confirm, the answer's
    /// buttons. It is the same thing you'd see by pulling the notch down.
    private var live: NotchModel.Turn? { query.isEmpty ? notch.turns.last : nil }
    /// Once that exchange is finished it is in the history too: don't show it twice.
    private var shownLive: UUID? {
        guard let t = live, t.done, let last = history.items.last, last.asked == t.asked, last.reply == t.reply else { return nil }
        return last.id
    }
    private var busy: Bool { if case .thinking = notch.activity { return true } else { return false } }
    private var ideas: [(symbol: String, text: String)] { Tips.chips(day: Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 0) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 30) {
                        let days = history.days(matching: query).reversed().map { (day: $0.day, items: $0.items.filter { $0.id != shownLive }) }.filter { !$0.items.isEmpty }
                        if days.isEmpty && live == nil { empty }
                        ForEach(days, id: \.day) { day in
                            DayMark(title: dayTitle(day.day))
                            ForEach(day.items) { item in
                                ChatBubble(item: item, notch: notch)
                                    .contextMenu {
                                        Button("Copy answer") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.reply, forType: .string) }
                                        Button("Ask again") { notch.submitInApp(item.asked) }
                                        Button("Delete", role: .destructive) { history.remove(item.id) }
                                    }
                            }
                        }
                        if let t = live {
                            if days.last.map({ !Calendar.current.isDateInToday($0.day) }) ?? true { DayMark(title: "Now") }
                            TurnView(turn: t, m: notch, inApp: true, bubbles: true, page: true)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: Self.column).frame(maxWidth: .infinity)
                    .padding(.horizontal, 26).padding(.top, 8).padding(.bottom, 14)
                }
                .scrollIndicators(.never)
                // Old messages slip under the header instead of being cut by its edge.
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.035), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom))
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: history.items.count) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: live?.reply) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: live?.cards.count) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: live?.id) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            }
            foot
        }
        .background(ChatBackdrop().ignoresSafeArea())
        .onAppear { typing = true }
    }

    /// The notch's top row, in the window: the face and what Shua is doing on the left, round glass buttons on the right.
    private var header: some View {
        HStack(spacing: 8) {
            let working = notch.activity != .idle
            ShuaAvatar(size: 40, working: working && notch.activity != .listening)
                .shadow(color: Color(red: 0.55, green: 0.45, blue: 1).opacity(working ? 0.55 : 0.25), radius: working ? 12 : 6)
            VStack(alignment: .leading, spacing: 2) {
                Text("Chats").font(Theme.font(20, .bold)).foregroundStyle(Theme.ink)
                HStack(spacing: 5) {
                    Circle().fill(dot).frame(width: 6, height: 6).shadow(color: dot.opacity(0.8), radius: 3)
                    Text(status).font(Theme.font(11.5, .medium)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).contentTransition(.opacity)
                }
            }
            .padding(.leading, 4)
            if notch.activity == .speaking || notch.activity == .listening { Bars(activity: notch.activity, level: notch.level, music: false).frame(width: 22, height: 14).transition(.opacity) }
            Spacer(minLength: 10)
            if searching {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.dim)
                    TextField("", text: $query, prompt: Text("Search your chats").foregroundStyle(.white.opacity(0.4)))
                        .textFieldStyle(.plain).font(Theme.font(12.5)).focused($finding)
                        .onExitCommand { closeSearch() }
                    if !query.isEmpty { Text("\(history.days(matching: query).reduce(0) { $0 + $1.items.count })").font(Theme.font(10.5, .semibold)).monospacedDigit().foregroundStyle(Theme.dim) }
                }
                .padding(.horizontal, 10).frame(width: 220, height: 26)
                .glassCapsule(level: .inset)
                .transition(.liquid)
            }
            IconButton(symbol: searching ? "xmark" : "magnifyingglass", help: searching ? "Close search" : "Search your chats", tint: searching ? Theme.accent : Theme.dim) {
                if searching { closeSearch() } else { withAnimation(Theme.snappy) { searching = true }; finding = true }
            }
            IconButton(symbol: notch.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", help: notch.muted ? "Turn Shua's voice on" : "Mute Shua's voice", tint: notch.muted ? Theme.dim : Theme.accent) { notch.muted.toggle() }
            IconButton(symbol: "square.and.pencil", help: "New conversation") { notch.newChat(); typing = true }
            IconButton(symbol: "ellipsis", help: "More") { more() }
        }
        .frame(maxWidth: Self.column).frame(maxWidth: .infinity)
        .padding(.horizontal, 26).padding(.top, 38).padding(.bottom, 10)
        .animation(Theme.snappy, value: notch.activity)
    }

    /// Green ready, blue listening, the accent while talking, amber while working: the same dot as the orb's chat.
    private var dot: Color {
        switch notch.activity {
        case .idle: return Color(red: 0.3, green: 0.85, blue: 0.5)
        case .listening: return Color(red: 0.4, green: 0.65, blue: 1)
        case .speaking: return Theme.accent
        default: return Color(red: 1, green: 0.75, blue: 0.3)
        }
    }

    private var status: String {
        switch notch.activity {
        case .listening: return notch.heard.isEmpty ? "Listening…" : notch.heard
        case .thinking(let what): return what.isEmpty ? "Thinking…" : what
        case .speaking: return "Talk over me to cut in"
        case .idle:
            if !query.isEmpty { return "Searching \(history.items.count) exchanges" }
            return history.items.isEmpty ? "Type here, or hold ⌃⌥ and talk" : "\(history.items.count) kept on this Mac"
        }
    }

    /// The notch's foot, with a field: chips for an idea, the talk button, the field, stop while Shua works, send.
    private var foot: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                let listening = notch.activity == .listening
                Button(action: notch.talk) {
                    Image(systemName: listening ? "waveform" : "mic.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(listening ? .black : Theme.accent)
                        .symbolEffect(.variableColor.iterative, isActive: listening)
                        .frame(width: 30, height: 30)
                        .background { if listening { Circle().fill(Theme.glow) } else { Color.clear.glassCircle(interactive: true) } }
                }
                .buttonStyle(PressStyle()).help(listening ? "Done" : "Talk (or hold ⌃⌥)")
                ZStack(alignment: .leading) {
                    // Our own hint: macOS draws a field's prompt in its own faint grey, whatever colour it's given.
                    if input.isEmpty {
                        Text(prompt).font(Theme.font(14)).foregroundStyle(.white.opacity(0.45)).lineLimit(1).allowsHitTesting(false)
                    }
                    TextField("", text: $input)
                        .textFieldStyle(.plain).font(Theme.font(14)).foregroundStyle(Theme.ink).focused($typing)
                        .onSubmit(send)
                }
                if busy || notch.activity == .speaking {
                    Button(action: notch.stop) {
                        Image(systemName: "stop.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.ink).frame(width: 28, height: 28).glassCircle(tint: .red, interactive: true)
                    }.buttonStyle(PressStyle()).help("Stop").transition(.liquid)
                }
                let ready = !input.trimmingCharacters(in: .whitespaces).isEmpty
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 12.5, weight: .bold)).foregroundStyle(ready ? .black : Theme.dim)
                        .frame(width: 30, height: 30)
                        .background { if ready { Circle().fill(Theme.glow) } else { Color.clear.glassCircle() } }
                }.buttonStyle(PressStyle()).disabled(!ready).help("Send (Return)")
            }
            .padding(.horizontal, 7).padding(.vertical, 7)
            .glass(22, level: .inset)
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.accent.opacity(typing ? 0.5 : 0), lineWidth: 1)
                .shadow(color: Theme.accent.opacity(typing ? 0.55 : 0), radius: 6).allowsHitTesting(false))
            .animation(Theme.hover, value: typing)
        }
        .frame(maxWidth: Self.column).frame(maxWidth: .infinity)
        .padding(.horizontal, 26).padding(.bottom, 18).padding(.top, 8)
        .animation(Theme.snappy, value: notch.activity)
        .animation(Theme.snappy, value: input.isEmpty)
    }

    private var prompt: String {
        if notch.activity == .listening { return notch.heard.isEmpty ? "Listening…" : notch.heard }
        if busy { return "Type a change, or \"stop\"" }
        return notch.turns.isEmpty ? "Message Shua" : "Reply, or ask something new"
    }

    private var empty: some View {
        VStack(spacing: 10) {
            ShuaFace(activity: .idle, level: 0, size: 34)
            Text(query.isEmpty ? "Nothing here yet" : "Nothing matches “\(query)”").font(Theme.font(15, .semibold)).foregroundStyle(Theme.ink)
            Text(query.isEmpty ? "Whatever you ask Shua, in the notch, by voice or on the lock screen, is kept here." : "Try fewer words, or a word from the answer.")
                .font(Theme.font(12)).foregroundStyle(Theme.dim.opacity(0.75))
        }
        .frame(maxWidth: .infinity).padding(.top, 110)
    }

    private func closeSearch() {
        withAnimation(Theme.snappy) { searching = false; query = "" }
        typing = true
    }

    /// A native menu from a glass button, as in the notch (a SwiftUI Menu would restyle its label).
    private func more() {
        let menu = NSMenu()
        menu.appearance = NSAppearance(named: .darkAqua)
        func item(_ title: String, _ symbol: String, _ run: @escaping () -> Void) {
            let i = ClosureItem(title: title, key: "", run)
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menu.addItem(i)
        }
        item("Notch Settings…", "gearshape") { SettingsNav.shared.page = .notch }
        menu.addItem(.separator())
        item("Clear All Chats…", "trash") {
            let alert = NSAlert()
            alert.messageText = "Clear all chats?"
            alert.informativeText = "This removes \(history.items.count) kept exchanges from this Mac. It can't be undone."
            alert.addButton(withTitle: "Clear"); alert.addButton(withTitle: "Cancel")
            alert.buttons.first?.hasDestructiveAction = true
            if alert.runModal() == .alertFirstButtonReturn { history.clear() }
        }
        menu.popUp(positioning: nil, at: NSPoint(x: NSEvent.mouseLocation.x - 8, y: NSEvent.mouseLocation.y - 14), in: nil)
    }

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        input = ""
        notch.submitInApp(text)
    }

    private func dayTitle(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.wide).month().day())
    }
}

/// The window's light, borrowed from the notch: true black at the top easing into the glass, the deep colour pooled
/// bottom right, a breath of the accent top left. Drawn once; nothing here animates.
struct ChatBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.85), location: 0), .init(color: .black.opacity(0.0), location: 0.2)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Theme.deep.opacity(0.26), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Theme.accent.opacity(0.07), .clear], center: .topLeading, startRadius: 0, endRadius: 320)
        }
        .allowsHitTesting(false)
    }
}

/// A day's heading: a hairline either side of a small glass pill.
struct DayMark: View {
    var title: String
    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
            Text(title).font(Theme.font(10.5, .semibold)).foregroundStyle(Theme.dim.opacity(0.8))
                .padding(.horizontal, 10).frame(height: 20).glassCapsule(level: .inset).fixedSize()
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
        }
        .padding(.top, 2)
    }
}

/// One kept exchange, laid out as the notch lays out the live one: what you said as a quiet line, then Shua's answer
/// on glass the full width of the column, then its cards.
struct ChatBubble: View {
    var item: ChatHistory.Item
    var notch: NotchModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // What you said: a bubble on the right, as in any chat, with the time underneath.
            HStack(spacing: 0) {
                Spacer(minLength: 120)
                VStack(alignment: .trailing, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if item.onLock || item.spoken {
                            Image(systemName: item.onLock ? "lock.fill" : "waveform").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent)
                        }
                        Text(item.asked).font(Theme.font(13.5, .medium)).foregroundStyle(Theme.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .bubble(mine: true)
                    Text(item.date, format: .dateTime.hour().minute()).font(Theme.font(10.5, .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.3))
                        .padding(.trailing, 6)
                }
            }
            // Shua's side: its orb, then what it did, what it read, its answer as plain text, its cards.
            HStack(alignment: .top, spacing: 12) {
                ShuaAvatar(size: 28)
                VStack(alignment: .leading, spacing: 10) {
                    if !item.steps.isEmpty { DoneSteps(steps: item.steps) }
                    if let sources = item.sources, !sources.isEmpty { SourceTrail(sources: sources) }
                    if !item.reply.isEmpty {
                        StreamingText(text: item.reply, done: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                    }
                    if let failed = item.failed {
                        Label(failed, systemImage: "exclamationmark.triangle.fill").font(Theme.font(12)).foregroundStyle(Color.orange.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(item.cards ?? []) { card in
                        AnswerCardView(card: card, handlers: CardHandlers(ask: notch.submitInApp, timer: { s, l in notch.startTimer(s, l) }))
                    }
                    if item.reply.isEmpty && item.failed == nil && (item.cards ?? []).isEmpty {
                        Text("No answer was kept for this one.").font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.35))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: Home: your Mac at a glance, and one tap to the things Shua does best

struct HomePane: View {
    @ObservedObject var notch: NotchModel
    @ObservedObject var lock: LockModel
    @ObservedObject var history: ChatHistory
    @ObservedObject var profile: MacProfile


    /// Things you can say that you might not know about, as cards two across; a tap runs one.
    private var trySaying: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Try saying") {
                Button(allTips ? "Fewer" : "All \(Tips.all.count)") { withAnimation(Theme.snappy) { allTips.toggle() } }
                    .buttonStyle(.plain).font(Theme.font(12, .medium)).foregroundStyle(Theme.accent)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: width < 600 ? 1 : 2), spacing: 10) {
                ForEach(Array(Tips.all.prefix(allTips ? Tips.all.count : 4).enumerated()), id: \.offset) { _, tip in
                    Button { notch.submit(tip.say) } label: {
                        HStack(alignment: .top, spacing: 11) {
                            Image(systemName: tip.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                                .frame(width: 30, height: 30).background(Circle().fill(Theme.accent.opacity(0.14)))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\u{201C}\(tip.say)\u{201D}").font(Theme.font(13, .semibold)).foregroundStyle(.white).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                Text(tip.does).font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12).frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
                        .glass(16, interactive: true)
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }

    /// An answer as one plain line: no markdown marks, no line breaks.
    static func oneLine(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\n", with: " ")
        for mark in ["**", "__", "`", "# ", "## ", "### "] { t = t.replacingOccurrences(of: mark, with: "") }
        t = t.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// A quiet section title with an optional action on the right.
    private func heading<A: View>(_ title: String, @ViewBuilder action: () -> A) -> some View {
        HStack {
            Text(title).font(Theme.font(13, .semibold)).foregroundStyle(.white.opacity(0.55))
            Spacer()
            action()
        }
        .padding(.horizontal, 4)
    }

    @State private var allTips = false
    /// The page's own width: tips sit two across, or one across in a narrow window.
    @State private var width: CGFloat = 700

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Color.clear.frame(height: 0).frame(maxWidth: .infinity)
                .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in if (w < 600) != (width < 600) { width = w } } })
            hero
            if let turn = notch.turns.last, !turn.asked.isEmpty { rightNow(turn) }
            else { trySaying }
            HStack(alignment: .top, spacing: 12) {
                upNext
                thisMac
            }
            .fixedSize(horizontal: false, vertical: true)
            if !history.items.isEmpty { recent }
        }
    }

    /// The top of Home: Shua, a greeting, and the one way in, on softly lit glass.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 18) {
                ZStack {
                    Circle().fill(RadialGradient(colors: [Theme.accent.opacity(0.45), .clear], center: .center, startRadius: 2, endRadius: 58))
                        .frame(width: 116, height: 116)
                    ShuaFace(activity: notch.activity, level: notch.level, size: 36)
                        .frame(width: 70, height: 70)
                        .background(Circle().fill(Color.black))
                        .overlay(Circle().strokeBorder(Theme.rim, lineWidth: 1))
                }
                .frame(width: 76, height: 76)
                VStack(alignment: .leading, spacing: 5) {
                    Text(greeting).font(Theme.font(28, .bold))
                    HStack(spacing: 6) {
                        Circle().fill(notch.brainReady ? Color(red: 0.3, green: 0.85, blue: 0.5) : Color(red: 1, green: 0.75, blue: 0.3)).frame(width: 7, height: 7)
                        Text(subtitle).font(Theme.font(13.5)).foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            // One way in, no shortcut tiles: the same chat as the orb.
            Button { OrbHome.enabled ? OrbHome.shared.showChat(focus: true) : notch.openChat() } label: {
                HStack(spacing: 12) {
                    Image(systemName: "sparkle").font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.accent)
                    Text("Ask Shua anything").font(Theme.font(15, .medium)).foregroundStyle(.white.opacity(0.7))
                    Spacer(minLength: 8)
                    Text("⌥Space").font(Theme.font(12, .medium)).foregroundStyle(.white.opacity(0.4))
                    Image(systemName: "mic.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.85))
                        .frame(width: 34, height: 34).glassCircle(tint: Theme.accent)
                }
                .padding(.leading, 18).padding(.trailing, 8).frame(height: 52)
                .glassCapsule(level: .inset, interactive: true)
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RadialGradient(colors: [Theme.accent.opacity(0.22), .clear], center: UnitPoint(x: 0.06, y: 0.12), startRadius: 0, endRadius: 440)
                LinearGradient(colors: [.white.opacity(0.04), .clear], startPoint: .top, endPoint: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .allowsHitTesting(false)
        }
        .glass(26)
    }

    private var upNext: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("Up next", systemImage: "calendar").font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.5))
                Spacer(minLength: 0)
                if let next = lock.next {
                    Text(next.title).font(Theme.font(16, .semibold)).lineLimit(2)
                    Text(next.when, format: .relative(presentation: .named)).font(Theme.font(12.5)).foregroundStyle(Theme.accent)
                } else {
                    Text("Nothing else today").font(Theme.font(16, .semibold))
                    if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
                        Button("Turn on Calendars") { SettingsNav.shared.page = .permissions }
                            .buttonStyle(.plain).font(Theme.font(12, .medium)).foregroundStyle(Theme.accent)
                            .help("Shua reads your Mac's calendars for Up next, the day sheet, meeting mode and the rain heads-up")
                    }
                }
                if let t = notch.timer {
                    HStack(spacing: 8) { TimerRing(timer: t, size: 16); Text(t.label).font(Theme.font(12.5, .medium)); TimerText(timer: t, size: 12.5) }
                }
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var thisMac: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("This Mac", systemImage: "laptopcomputer").font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.5))
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 0) {
                    if let b = lock.battery { Stat(value: "\(b.percent)%", label: b.charging ? "Charging" : "Battery"); Spacer(minLength: 10) }
                    Stat(value: "\(history.items.count)", label: "Chats")
                    Spacer(minLength: 10)
                    Stat(value: profile.learned == nil ? "—" : "\(profile.facts)", label: "Things known")
                    Spacer(minLength: 0)
                }
                if let o = lock.output {
                    Label("Sound on \(o.name)", systemImage: "speaker.wave.2.fill").font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.45))
                }
            }
            .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// The last three things you asked, newest first; a tap opens Chats.
    private var recent: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Recent chats") {
                Button("See all") { SettingsNav.shared.page = .chats }
                    .buttonStyle(.plain).font(Theme.font(12, .medium)).foregroundStyle(Theme.accent)
            }
            Card {
                ForEach(Array(history.items.suffix(3).reversed().enumerated()), id: \.element.id) { i, item in
                    if i > 0 { Rectangle().fill(.white.opacity(0.06)).frame(height: 1).padding(.leading, 56) }
                    Button { SettingsNav.shared.page = .chats } label: {
                        HStack(alignment: .center, spacing: 12) {
                            Image(systemName: item.spoken ? "waveform" : "text.bubble.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                                .frame(width: 30, height: 30).background(Circle().fill(Theme.accent.opacity(0.14)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.asked).font(Theme.font(13, .semibold)).lineLimit(1)
                                Text(Self.oneLine(item.reply)).font(Theme.font(12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Text(item.date, format: .relative(presentation: .named)).font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.25))
                        }
                        .padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// What you and Shua are on right now: the question, the answer as it arrives, and the pages it has to do with.
    private func rightNow(_ turn: NotchModel.Turn) -> some View {
        let pages = SettingsPage.related(to: turn.asked)
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    if !turn.done { PulseDot() }
                    Text(turn.done ? "Just now" : "Right now").font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.5))
                    Spacer()
                    Button("Open chat") { SettingsNav.shared.page = .chats }.buttonStyle(.plain).font(Theme.font(12, .medium)).foregroundStyle(Theme.accent)
                }
                Text(turn.asked).font(Theme.font(15, .semibold)).lineLimit(2)
                if !turn.reply.isEmpty {
                    Text(AnswerText.prepare(turn.reply, streaming: !turn.done)).font(Theme.font(13)).foregroundStyle(.white.opacity(0.7)).lineLimit(4)
                } else if let step = turn.steps.last, !turn.done {
                    Text(step).font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                if !pages.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(pages) { p in
                            Button { SettingsNav.shared.page = p } label: {
                                HStack(spacing: 6) { Tile(symbol: p.symbol, color: p.color, size: 18); Text(p.title).font(Theme.font(12, .medium)) }
                                    .padding(.leading, 5).padding(.trailing, 10).padding(.vertical, 4).glassCapsule(level: .inset, interactive: true)
                            }.buttonStyle(PressStyle())
                        }
                    }
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
        .transition(.liquid)
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        let part = h < 5 ? "Up late" : h < 12 ? "Good morning" : h < 17 ? "Good afternoon" : "Good evening"
        let first = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? part : "\(part), \(first)"
    }

    private var subtitle: String {
        notch.brainReady ? "Shua is ready. Hold ⌃⌥ anywhere to talk, or click the orb." : "Shua is waking up…"
    }
}

struct Stat: View {
    var value: String
    var label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(Theme.font(11)).foregroundStyle(.white.opacity(0.5))
        }
    }
}
