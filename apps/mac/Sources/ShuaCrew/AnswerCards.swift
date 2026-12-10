import AppKit
import SwiftUI

/// A card Shua draws with an answer: weather, a list, choices, steps, numbers, sources, a schedule. Shua decides the
/// shape (its `show` tool); the app draws it the same way in the notch, on the lock screen and in Chats, and its
/// buttons ask a follow-up, open a link, copy text or start a timer.
struct AnswerCard: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: String
    var title: String?
    var subtitle: String?
    var symbol: String?
    var value: String?
    /// A picture across the top of the card (an https address).
    var image: String?
    var items: [Item] = []
    var actions: [Action] = []

    struct Item: Codable, Equatable, Hashable {
        var title: String
        var detail: String?
        var value: String?
        var symbol: String?
        var progress: Double?
        var url: String?
        var ask: String?
        /// A picture for this row (an https address). Rows that link to a page get that page's own picture without it.
        var image: String?
    }
    struct Action: Codable, Equatable, Hashable {
        var label: String
        var symbol: String?
        var ask: String?
        var url: String?
        var copy: String?
        var timer: Double?
    }

    init?(_ a: [String: Any]) {
        guard let kind = a["kind"] as? String else { return nil }
        self.kind = kind
        title = a["title"] as? String
        subtitle = a["subtitle"] as? String
        symbol = a["symbol"] as? String
        value = a["value"] as? String
        image = a["image"] as? String
        items = (a["items"] as? [[String: Any]] ?? []).prefix(12).compactMap { i in
            guard let t = i["title"] as? String else { return nil }
            return Item(title: t, detail: i["detail"] as? String, value: i["value"] as? String, symbol: i["symbol"] as? String,
                        progress: (i["progress"] as? Double) ?? (i["progress"] as? Int).map(Double.init), url: i["url"] as? String, ask: i["ask"] as? String, image: i["image"] as? String)
        }
        actions = (a["actions"] as? [[String: Any]] ?? []).prefix(4).compactMap { x in
            guard let l = x["label"] as? String else { return nil }
            return Action(label: l, symbol: x["symbol"] as? String, ask: x["ask"] as? String, url: x["url"] as? String, copy: x["copy"] as? String,
                          timer: (x["timer"] as? Double) ?? (x["timer"] as? Int).map(Double.init))
        }
    }
}

/// What a tap on a card does, handed in by whoever shows it (the notch, the lock card, the app).
struct CardHandlers {
    var ask: (String) -> Void
    var timer: (Double, String?) -> Void
    var locked = false
    func open(_ url: String) {
        guard !locked, let u = URL(string: url), u.scheme == "https" || u.scheme == "http" else { return }
        NSWorkspace.shared.open(u)
    }
    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct AnswerCardView: View {
    var card: AnswerCard
    var handlers: CardHandlers
    var compact = false
    @State private var checked: Set<Int> = []
    @State private var picked: Int?
    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let image = card.image, LinkPreview.enabled {
                LinkPicture(page: nil, image: image, radius: 11) { Image(systemName: "photo").font(.system(size: 18)).foregroundStyle(.white.opacity(0.25)) }
                    .frame(height: compact ? 84 : 112).frame(maxWidth: .infinity)
            }
            header
            content
            if !card.actions.isEmpty { actions }
        }
        .padding(12)
        .glass(16, tint: tint)
        .scaleEffect(appeared ? 1 : 0.96, anchor: .top)
        .blur(radius: appeared ? 0 : 6)
        .opacity(appeared ? 1 : 0)
        .onAppear { withAnimation(Theme.liquid) { appeared = true } }
    }

    private var tint: Color {
        switch card.kind {
        case "weather": Color(red: 0.4, green: 0.75, blue: 1)
        case "images": Color(red: 0.45, green: 0.6, blue: 1)
        case "steps": .green
        case "lesson": Color(red: 0.55, green: 0.5, blue: 1)
        case "choices": .purple
        case "stats", "progress": .orange
        case "schedule": .red
        case "brief": .orange
        default: Theme.accent
        }
    }

    private var defaultSymbol: String {
        switch card.kind {
        case "weather": "cloud.sun.fill"; case "images": "photo.on.rectangle.angled"; case "list": "list.bullet"; case "stats": "chart.bar.fill"; case "steps": "checklist"; case "lesson": "graduationcap.fill"
        case "choices": "hand.point.up.left.fill"; case "links": "link"; case "progress": "chart.line.uptrend.xyaxis"
        case "schedule": "calendar"; case "brief": "sun.horizon.fill"; default: "sparkles"
        }
    }

    @ViewBuilder private var header: some View {
        if card.title != nil || card.kind == "weather" {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: card.symbol ?? defaultSymbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: card.kind == "weather" ? 30 : 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: card.kind == "weather" ? 40 : 22)
                VStack(alignment: .leading, spacing: 1) {
                    if let t = card.title { Text(t).font(Theme.font(14, .semibold)).foregroundStyle(.white).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                    if let s = card.subtitle { Text(s).font(Theme.font(12)).foregroundStyle(.white.opacity(0.55)).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 4)
                if let v = card.value {
                    Text(v).font(.system(size: card.kind == "weather" ? 30 : 20, weight: .bold, design: .rounded)).foregroundStyle(.white).monospacedDigit()
                        .lineLimit(1).fixedSize().contentTransition(.numericText())
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        let items = Array(card.items.prefix(compact ? 6 : 12).enumerated())
        switch card.kind {
        case "weather", "stats":
            // A strip of tiles: hours or days for weather, figures for stats.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items, id: \.offset) { i, item in
                        VStack(spacing: 5) {
                            Text(item.title).font(Theme.font(11, .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                            if let s = item.symbol { Image(systemName: s).symbolRenderingMode(.multicolor).font(.system(size: 15)) }
                            if let v = item.value { Text(v).font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.white).monospacedDigit() }
                            if let d = item.detail { Text(d).font(Theme.font(10)).foregroundStyle(.white.opacity(0.5)).lineLimit(1) }
                        }
                        .frame(minWidth: 52).padding(.vertical, 8).padding(.horizontal, 8)
                        .glass(12, level: .inset, interactive: item.url != nil || item.ask != nil)
                        .onTapGesture { tap(item) }
                        .liquidIn(i, base: 0.08)
                    }
                }
            }
        case "steps":
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.offset) { i, item in
                    Button { withAnimation(Theme.snappy) { if checked.contains(i) { checked.remove(i) } else { checked.insert(i) } } } label: {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: checked.contains(i) ? "checkmark.circle.fill" : "\(i + 1).circle")
                                .font(.system(size: 15, weight: .semibold)).foregroundStyle(checked.contains(i) ? Color.green : .white.opacity(0.6))
                                .contentTransition(.symbolEffect(.replace))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(Theme.font(13, .medium)).foregroundStyle(.white.opacity(checked.contains(i) ? 0.45 : 0.95))
                                    .strikethrough(checked.contains(i), color: .white.opacity(0.4))
                                if let d = item.detail { Text(d).font(Theme.font(12)).foregroundStyle(.white.opacity(0.5)) }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 3).padding(.horizontal, 4)
                        .contentShape(Rectangle())
                        .modifier(HoverGlow())
                    }
                    .buttonStyle(.plain)
                    .liquidIn(i, base: 0.08)
                }
                if !items.isEmpty {
                    GlassBar(value: Double(checked.count) / Double(items.count), tint: .green).padding(.top, 2)
                }
            }
        case "lesson":
            // Coach mode: the lesson's steps, done ones ticked, the current one lit, a bar for how far along.
            let current = items.first(where: { ($0.element.progress ?? 0) < 1 })?.offset
            VStack(alignment: .leading, spacing: 7) {
                ForEach(items, id: \.offset) { i, item in
                    let done = (item.progress ?? 0) >= 1, now = i == current
                    HStack(alignment: .top, spacing: 9) {
                        ZStack {
                            Circle().fill(done ? tint : now ? tint.opacity(0.25) : Color.white.opacity(0.06)).frame(width: 20, height: 20)
                            if done { Image(systemName: "checkmark").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(.white) }
                            else { Text("\(i + 1)").font(Theme.font(11, .bold)).foregroundStyle(.white.opacity(now ? 1 : 0.5)) }
                        }
                        .overlay(Circle().strokeBorder(now ? tint : .clear, lineWidth: 1.5).scaleEffect(now && appeared ? 1.35 : 1).opacity(now && appeared ? 0 : 1)
                            .animation(now ? .easeOut(duration: 1.4).repeatForever(autoreverses: false) : .default, value: appeared))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(Theme.font(13, now ? .semibold : .medium)).foregroundStyle(.white.opacity(done ? 0.45 : now ? 1 : 0.7))
                            if now, let d = item.detail { Text(d).font(Theme.font(12)).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, now ? 6 : 0).padding(.horizontal, now ? 8 : 0)
                    .background { if now { Color.clear.glass(12, tint: tint, level: .inset) } }
                    .liquidIn(i, base: 0.08)
                }
                let doneCount = items.filter { ($0.element.progress ?? 0) >= 1 }.count
                if !items.isEmpty {
                    GlassBar(value: Double(doneCount) / Double(items.count), tint: tint).padding(.top, 2)
                }
            }
        case "choices":
            VStack(spacing: 6) {
                ForEach(items, id: \.offset) { i, item in
                    Button { picked = i; tap(item, fallback: "I pick: \(item.title)") } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.symbol ?? (picked == i ? "largecircle.fill.circle" : "circle")).foregroundStyle(picked == i ? tint : .white.opacity(0.5))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(Theme.font(13, .semibold)).foregroundStyle(.white)
                                if let d = item.detail { Text(d).font(Theme.font(12)).foregroundStyle(.white.opacity(0.55)).lineLimit(2) }
                            }
                            Spacer()
                            if let v = item.value { Text(v).font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.8)) }
                        }
                        .padding(10)
                        .glass(12, tint: picked == i ? tint : nil, level: .inset, selected: picked == i, interactive: true)
                    }
                    .buttonStyle(PressStyle())
                    .liquidIn(i, base: 0.08)
                }
            }
        case "progress":
            VStack(spacing: 8) {
                ForEach(items, id: \.offset) { i, item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.title).font(Theme.font(13, .medium)).foregroundStyle(.white)
                            Spacer()
                            Text(item.value ?? "\(Int((item.progress ?? 0) * 100))%").font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.7)).monospacedDigit()
                        }
                        GlassBar(value: appeared ? item.progress ?? 0 : 0, tint: tint)
                    }
                    .contentShape(Rectangle()).onTapGesture { tap(item) }
                    .liquidIn(i, base: 0.08)
                }
            }
        case "images":
            // A strip of real pictures: each tile is the picture Shua named, or the linked page's own.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(items, id: \.offset) { i, item in
                        Button { tap(item) } label: {
                            LinkPicture(page: item.url, image: item.image, radius: 12) {
                                Image(systemName: item.symbol ?? "photo").font(.system(size: 20, weight: .medium)).foregroundStyle(tint.opacity(0.7))
                            }
                            .frame(width: compact ? 118 : 146, height: compact ? 82 : 100)
                            .overlay(alignment: .bottomLeading) {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(item.title).font(Theme.font(11.5, .semibold)).foregroundStyle(.white).lineLimit(1)
                                    if let d = item.detail { Text(d).font(Theme.font(10)).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                                }
                                .padding(.horizontal, 8).padding(.bottom, 6).padding(.top, 18)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12, style: .continuous))
                            }
                        }
                        .buttonStyle(PressStyle())
                        .disabled(item.url == nil && item.ask == nil)
                        .liquidIn(i, base: 0.08)
                    }
                }
            }
        case "note":
            EmptyView()
        default: // list, links, schedule
            VStack(spacing: 2) {
                ForEach(items, id: \.offset) { i, item in
                    Button { tap(item) } label: {
                        HStack(spacing: 10) {
                            if card.kind == "schedule" {
                                Text(item.value ?? "").font(Theme.font(12, .semibold)).foregroundStyle(tint).monospacedDigit().frame(width: 52, alignment: .leading)
                                Capsule().fill(tint.opacity(0.7)).frame(width: 3, height: 26)
                            } else {
                                if LinkPreview.enabled, item.image != nil || (card.kind == "links" && item.url != nil) {
                                    // The page's own picture; until it arrives (or if it has none), the site's initial.
                                    let host = item.url.flatMap { URL(string: $0)?.host } ?? ""
                                    let name = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                                    LinkPicture(page: item.url, image: item.image, radius: 9) {
                                        if name.isEmpty { Image(systemName: item.symbol ?? "photo").font(.system(size: 13, weight: .semibold)).foregroundStyle(tint) }
                                        else {
                                            Text(String(name.prefix(1)).uppercased()).font(.system(size: 11, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                                                .frame(width: 22, height: 22).background(Circle().fill(SourceChip.color(for: name)))
                                        }
                                    }
                                    .frame(width: 44, height: 44)
                                } else if card.kind == "links", item.symbol == nil, let host = item.url.flatMap({ URL(string: $0)?.host }) {
                                    // The site's initial on its own colour, the same badge as in the research trail.
                                    let name = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                                    Text(String(name.prefix(1)).uppercased()).font(.system(size: 9.5, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                                        .frame(width: 18, height: 18).background(Circle().fill(SourceChip.color(for: name)))
                                } else {
                                    Image(systemName: item.symbol ?? (card.kind == "links" ? "globe" : "circle.fill"))
                                        .font(.system(size: card.kind == "links" || item.symbol != nil ? 12 : 5, weight: .semibold))
                                        .foregroundStyle(tint).frame(width: 18)
                                }
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(Theme.font(13, .medium)).foregroundStyle(.white).lineLimit(2)
                                if let d = item.detail { Text(d).font(Theme.font(12)).foregroundStyle(.white.opacity(0.52)).lineLimit(2) }
                            }
                            Spacer(minLength: 4)
                            if card.kind != "schedule", let v = item.value { Text(v).font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.75)).monospacedDigit() }
                            if item.url != nil || item.ask != nil { Image(systemName: item.url != nil ? "arrow.up.right" : "chevron.right").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white.opacity(0.35)) }
                        }
                        .padding(.vertical, 6).padding(.horizontal, 6)
                        .contentShape(Rectangle())
                        .modifier(HoverGlow())
                    }
                    .buttonStyle(PressStyle())
                    .disabled(item.url == nil && item.ask == nil)
                    .liquidIn(i, base: 0.08)
                    if i < items.count - 1 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 0.5).padding(.leading, LinkPreview.enabled && (item.image != nil || (card.kind == "links" && item.url != nil)) ? 60 : 34) }
                }
            }
        }
    }

    private var actions: some View {
        ScrollView(.horizontal, showsIndicators: false) { actionRow.padding(.vertical, 1) }
    }

    private var actionRow: some View {
        HStack(spacing: 6) {
            ForEach(card.actions, id: \.self) { a in
                Button { run(a) } label: {
                    HStack(spacing: 5) {
                        if let s = a.symbol ?? (a.timer != nil ? "timer" : a.url != nil ? "arrow.up.right" : a.copy != nil ? "doc.on.doc" : nil) {
                            Image(systemName: s).font(.system(size: 10.5, weight: .bold))
                        }
                        Text(a.label).font(Theme.font(12, .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .fixedSize()
                    .padding(.horizontal, 11).frame(height: 28)
                    .glassCapsule(tint: tint, interactive: true)
                }
                .buttonStyle(PressStyle())
                .disabled(handlers.locked && a.url != nil && a.ask == nil)
            }
            Spacer(minLength: 0)
        }
    }

    private func tap(_ item: AnswerCard.Item, fallback: String? = nil) {
        if let url = item.url { handlers.open(url) }
        else if let ask = item.ask ?? fallback { handlers.ask(ask) }
    }

    private func run(_ a: AnswerCard.Action) {
        if let seconds = a.timer { handlers.timer(seconds, a.label) }
        else if let url = a.url { handlers.open(url) }
        else if let text = a.copy { handlers.copy(text) }
        else if let ask = a.ask { handlers.ask(ask) }
    }
}

/// A progress bar in glass: a sunk track and a lit fill that flows to its value.
struct GlassBar: View {
    var value: Double
    var tint: Color
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.35))
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(LinearGradient(colors: [tint.opacity(0.7), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(value > 0 ? 6 : 0, g.size.width * CGFloat(min(max(value, 0), 1))))
                    .shadow(color: tint.opacity(0.5), radius: 4)
            }
        }
        .frame(height: 6)
        .animation(.spring(response: 0.7, dampingFraction: 0.85), value: value)
    }
}
