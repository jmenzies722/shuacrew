import AppKit
import EventKit
import ShuaCrewCore
import SwiftUI

// MARK: Chats: every conversation with Shua, searchable, and a place to keep talking

struct ChatsPane: View {
    @ObservedObject var notch: NotchModel
    @ObservedObject var history: ChatHistory
    @State private var query = ""
    @State private var input = ""
    @FocusState private var typing: Bool

    /// The exchange in progress (not in the history until it finishes).
    private var live: NotchModel.Turn? { notch.turns.last.flatMap { $0.done ? nil : $0 } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Tile(symbol: "bubble.left.and.bubble.right.fill", color: .green, size: 26)
                Text("Chats").font(Theme.font(20, .bold))
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                    TextField("Search", text: $query).textFieldStyle(.plain).font(Theme.font(12.5))
                }
                .padding(.horizontal, 10).frame(width: 200, height: 30)
                .glassCapsule(level: .inset)
                Menu {
                    Button("Clear all chats", role: .destructive) { history.clear() }
                } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            .padding(.horizontal, 26).padding(.top, 40).padding(.bottom, 12)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        let days = history.days(matching: query)
                        if days.isEmpty && live == nil {
                            empty
                        }
                        ForEach(days, id: \.day) { day in
                            Text(dayTitle(day.day)).font(Theme.font(11.5, .semibold)).foregroundStyle(.white.opacity(0.4))
                                .frame(maxWidth: .infinity).padding(.top, 6)
                            ForEach(day.items) { item in
                                ChatBubble(asked: item.asked, reply: item.reply, date: item.date, steps: item.steps, spoken: item.spoken,
                                           looked: item.looked, onLock: item.onLock, failed: item.failed, working: false, cards: item.cards ?? [], notch: notch)
                                    .contextMenu {
                                        Button("Copy answer") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.reply, forType: .string) }
                                        Button("Ask again") { notch.submitInApp(item.asked) }
                                        Button("Delete", role: .destructive) { history.remove(item.id) }
                                    }
                            }
                        }
                        if let t = live, query.isEmpty {
                            ChatBubble(asked: t.asked, reply: t.reply, date: Date(), steps: t.steps, spoken: t.spoken, looked: t.looked,
                                       onLock: t.onLock, failed: t.failed, working: true, cards: t.cards, notch: notch)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 26).padding(.bottom, 12)
                }
                .scrollIndicators(.never)
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: history.items.count) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: live?.reply) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }

            HStack(spacing: 8) {
                ShuaFace(activity: notch.activity, level: notch.level, size: 18)
                TextField("", text: $input, prompt: Text("Message Shua").foregroundStyle(.white.opacity(0.4)))
                    .textFieldStyle(.plain).font(Theme.font(14)).focused($typing)
                    .onSubmit(send)
                Button(action: notch.talk) {
                    Image(systemName: notch.activity == .listening ? "waveform" : "mic.fill").font(.system(size: 12.5, weight: .bold))
                        .frame(width: 30, height: 30).glassCircle(interactive: true)
                }.buttonStyle(PressStyle()).help("Talk")
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 12.5, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 30, height: 30).background(Circle().fill(Theme.glow))
                }.buttonStyle(PressStyle()).disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.leading, 12).padding(.trailing, 7).padding(.vertical, 7)
            .glass(22, level: .inset)
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.accent.opacity(typing ? 0.5 : 0), lineWidth: 1)
                .shadow(color: Theme.accent.opacity(typing ? 0.55 : 0), radius: 6).allowsHitTesting(false))
            .animation(Theme.hover, value: typing)
            .padding(.horizontal, 22).padding(.bottom, 18).padding(.top, 6)
        }
        .onAppear { typing = true }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            ShuaFace(activity: .idle, level: 0, size: 34)
            Text(query.isEmpty ? "No chats yet" : "Nothing matches “\(query)”").font(Theme.font(15, .semibold))
            Text("Everything you ask Shua, in the notch, by voice or on the lock screen, shows up here.").font(Theme.font(12)).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity).padding(.top, 120)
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

struct ChatBubble: View {
    var asked: String
    var reply: String
    var date: Date
    var steps: [String]
    var spoken: Bool
    var looked: Bool
    var onLock: Bool
    var failed: String?
    var working: Bool
    var cards: [AnswerCard] = []
    var notch: NotchModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Spacer(minLength: 120)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(asked).font(Theme.font(13.5, .medium)).textSelection(.enabled)
                        .padding(.horizontal, 13).padding(.vertical, 8)
                        .bubble(mine: true)
                    HStack(spacing: 5) {
                        if onLock { Image(systemName: "lock.fill") }
                        if spoken { Image(systemName: "waveform") }
                        if looked { Image(systemName: "eye.fill") }
                        Text(date, format: .dateTime.hour().minute())
                    }
                    .font(Theme.font(10, .medium)).foregroundStyle(.white.opacity(0.35))
                }
            }
            HStack(alignment: .top, spacing: 10) {
                ShuaFace(activity: working ? .thinking("") : .idle, level: 0, size: 16).padding(.top, 3)
                VStack(alignment: .leading, spacing: 6) {
                    if !steps.isEmpty { FlowSteps(steps: steps, active: working ? steps.last : nil) }
                    if !reply.isEmpty {
                        StreamingText(text: reply, done: !working).padding(.horizontal, 13).padding(.vertical, 10).bubble(mine: false)
                    } else if working {
                        Thinking().padding(.horizontal, 13).padding(.vertical, 7).bubble(mine: false)
                    }
                    if let failed { Label(failed, systemImage: "exclamationmark.triangle.fill").font(Theme.font(12)).foregroundStyle(.orange) }
                    if let notch {
                        ForEach(cards) { card in
                            AnswerCardView(card: card, handlers: CardHandlers(ask: notch.submitInApp, timer: { s, l in notch.startTimer(s, l) })).frame(maxWidth: 460, alignment: .leading)
                        }
                    }
                }
                Spacer(minLength: 60)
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

    private let actions: [(String, String, Color, String)] = [
        ("sun.max.fill", "Brief me", .orange, "Give me a quick briefing: what's next on my calendar, anything due, and one headline that matters to me."),
        ("eye.fill", "My screen", .teal, "What's on my screen right now, and is there anything I should do about it?"),
        ("tray.full.fill", "Tidy Downloads", .blue, "Look at my Downloads folder and suggest what to tidy up. Don't delete anything yet."),
        ("timer", "Focus 25", .pink, "Start a 25 minute focus timer."),
        ("music.note", "Play something", .purple, "Play something good for focusing."),
        ("newspaper.fill", "Tech news", .indigo, "What are the three biggest tech stories today? One line each, with sources."),
        ("externaldrive.fill", "Free up space", .gray, "How much disk space do I have, and what are the biggest things I could clear?"),
        ("moon.fill", "Wind down", Color(red: 0.3, green: 0.3, blue: 0.7), "Turn on dark mode, set the volume to 25%, and play something calm."),
    ]

    /// Things you can say that you might not know about; a tap runs one.
    private var trySaying: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("Try saying", systemImage: "quote.bubble").font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.5))
                ForEach(Array(Tips.all.enumerated()), id: \.offset) { _, tip in
                    Button { notch.submit(tip.say) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: tip.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent).frame(width: 18)
                            Text("\u{201C}\(tip.say)\u{201D}").font(Theme.font(13, .medium)).foregroundStyle(.white).lineLimit(1)
                            Text(tip.does).font(Theme.font(12)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
    }

    /// The page's own width: eight shortcuts sit four across, or two across in a narrow window (never a ragged row).
    @State private var width: CGFloat = 700

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Color.clear.frame(height: 0).frame(maxWidth: .infinity)
                .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in if (w < 600) != (width < 600) { width = w } } })
            HStack(alignment: .center, spacing: 18) {
                ShuaFace(activity: notch.activity, level: notch.level, size: 40)
                    .frame(width: 76, height: 76)
                    .background(Circle().fill(Color.black))
                    .overlay(Circle().strokeBorder(Theme.rim, lineWidth: 1))
                    .shadow(color: Theme.accent.opacity(0.35), radius: 18)
                VStack(alignment: .leading, spacing: 4) {
                    Text(greeting).font(Theme.font(24, .bold))
                    Text(subtitle).font(Theme.font(13)).foregroundStyle(.white.opacity(0.6))
                }
            }

            if let turn = notch.turns.last, !turn.asked.isEmpty { rightNow(turn) }
            else { trySaying }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: width < 600 ? 2 : 4), spacing: 10) {
                ForEach(actions, id: \.1) { a in
                    Button { notch.submitInApp(a.3); SettingsNav.shared.page = .chats } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            Tile(symbol: a.0, color: a.2, size: 30)
                            Text(a.1).font(Theme.font(13, .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .glass(16, tint: a.2, interactive: true)
                    }
                    .buttonStyle(PressStyle())
                }
            }

            HStack(alignment: .top, spacing: 12) {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Up next", systemImage: "calendar").font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.5))
                        if let next = lock.next {
                            Text(next.title).font(Theme.font(15, .semibold)).lineLimit(1)
                            Text(next.when, format: .relative(presentation: .named)).font(Theme.font(12)).foregroundStyle(.white.opacity(0.6))
                        } else {
                            Text("Nothing else today").font(Theme.font(15, .semibold))
                            if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
                            Button("Turn on Calendars") { SettingsNav.shared.page = .permissions }
                                .buttonStyle(.plain).font(Theme.font(11.5, .medium)).foregroundStyle(Theme.accent)
                                .help("Shua reads your Mac's calendars for Up next, the day sheet, meeting mode and the rain heads-up")
                            }
                        }
                        if let t = notch.timer {
                            HStack(spacing: 8) { TimerRing(timer: t, size: 16); Text(t.label).font(Theme.font(12.5, .medium)); TimerText(timer: t, size: 12.5) }
                        }
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                }
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("This Mac", systemImage: "laptopcomputer").font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.5))
                        HStack(spacing: 16) {
                            if let b = lock.battery { Stat(value: "\(b.percent)%", label: b.charging ? "Charging" : "Battery") }
                            Stat(value: "\(history.items.count)", label: "Chats")
                            Stat(value: profile.learned == nil ? "—" : "\(profile.facts)", label: "Things known")
                        }
                        Text(lock.output.map { "Sound on \($0.name)" } ?? "").font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.45))
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if let last = history.items.last {
                Card {
                    Button { SettingsNav.shared.page = .chats } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "bubble.left.fill").foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(last.asked).font(Theme.font(13, .semibold)).lineLimit(1)
                                Text(last.reply).font(Theme.font(12)).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.3))
                        }
                        .padding(14).contentShape(Rectangle())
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
        notch.brainReady ? "Shua is ready. Hold ⌃⌥ anywhere to talk, or tap one of these." : "Shua is waking up…"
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
