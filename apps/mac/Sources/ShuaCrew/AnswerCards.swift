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
        items = (a["items"] as? [[String: Any]] ?? []).prefix(12).compactMap { i in
            guard let t = i["title"] as? String else { return nil }
            return Item(title: t, detail: i["detail"] as? String, value: i["value"] as? String, symbol: i["symbol"] as? String,
                        progress: (i["progress"] as? Double) ?? (i["progress"] as? Int).map(Double.init), url: i["url"] as? String, ask: i["ask"] as? String)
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
            header
            content
            if !card.actions.isEmpty { actions }
        }
        .padding(12)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(RadialGradient(colors: [tint.opacity(0.22), .clear], center: .topLeading, startRadius: 0, endRadius: 260))
            }
        )
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
        .scaleEffect(appeared ? 1 : 0.96, anchor: .top)
        .opacity(appeared ? 1 : 0)
        .onAppear { withAnimation(Theme.spring) { appeared = true } }
    }

    private var tint: Color {
        switch card.kind {
        case "weather": Color(red: 0.4, green: 0.75, blue: 1)
        case "steps": .green
        case "choices": .purple
        case "stats", "progress": .orange
        case "schedule": .red
        default: Theme.accent
        }
    }

    private var defaultSymbol: String {
        switch card.kind {
        case "weather": "cloud.sun.fill"; case "list": "list.bullet"; case "stats": "chart.bar.fill"; case "steps": "checklist"
        case "choices": "hand.point.up.left.fill"; case "links": "link"; case "progress": "chart.line.uptrend.xyaxis"
        case "schedule": "calendar"; default: "sparkles"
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
                    if let t = card.title { Text(t).font(Theme.font(13.5, .semibold)).foregroundStyle(.white).lineLimit(2) }
                    if let s = card.subtitle { Text(s).font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(2) }
                }
                Spacer(minLength: 4)
                if let v = card.value {
                    Text(v).font(.system(size: card.kind == "weather" ? 30 : 20, weight: .bold, design: .rounded)).foregroundStyle(.white).monospacedDigit()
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
                            Text(item.title).font(Theme.font(10.5, .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                            if let s = item.symbol { Image(systemName: s).symbolRenderingMode(.multicolor).font(.system(size: 15)) }
                            if let v = item.value { Text(v).font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.white).monospacedDigit() }
                            if let d = item.detail { Text(d).font(Theme.font(10)).foregroundStyle(.white.opacity(0.5)).lineLimit(1) }
                        }
                        .frame(minWidth: 52).padding(.vertical, 8).padding(.horizontal, 6)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.06)))
                        .onTapGesture { tap(item) }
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
                                if let d = item.detail { Text(d).font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.5)) }
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if !items.isEmpty {
                    ProgressView(value: Double(checked.count), total: Double(items.count)).tint(.green).padding(.top, 2)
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
                                if let d = item.detail { Text(d).font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.55)).lineLimit(2) }
                            }
                            Spacer()
                            if let v = item.value { Text(v).font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.8)) }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(picked == i ? 0.12 : 0.05)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(picked == i ? tint.opacity(0.8) : .clear, lineWidth: 1.2))
                    }
                    .buttonStyle(PressStyle())
                }
            }
        case "progress":
            VStack(spacing: 8) {
                ForEach(items, id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.title).font(Theme.font(12.5, .medium)).foregroundStyle(.white)
                            Spacer()
                            Text(item.value ?? "\(Int((item.progress ?? 0) * 100))%").font(Theme.font(11.5, .semibold)).foregroundStyle(.white.opacity(0.7)).monospacedDigit()
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.1))
                                Capsule().fill(LinearGradient(colors: [tint, tint.opacity(0.6)], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: g.size.width * CGFloat(min(max(item.progress ?? 0, 0), 1)) * (appeared ? 1 : 0))
                                    .animation(.easeOut(duration: 0.8).delay(0.1), value: appeared)
                            }
                        }
                        .frame(height: 6)
                    }
                    .contentShape(Rectangle()).onTapGesture { tap(item) }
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
                                Text(item.value ?? "").font(Theme.font(11.5, .semibold)).foregroundStyle(tint).monospacedDigit().frame(width: 52, alignment: .leading)
                                Capsule().fill(tint.opacity(0.7)).frame(width: 3, height: 26)
                            } else {
                                Image(systemName: item.symbol ?? (card.kind == "links" ? "globe" : "circle.fill"))
                                    .font(.system(size: card.kind == "links" || item.symbol != nil ? 12 : 5, weight: .semibold))
                                    .foregroundStyle(tint).frame(width: 18)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(Theme.font(13, .medium)).foregroundStyle(.white).lineLimit(2)
                                if let d = item.detail { Text(d).font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.52)).lineLimit(2) }
                            }
                            Spacer(minLength: 4)
                            if card.kind != "schedule", let v = item.value { Text(v).font(Theme.font(12, .semibold)).foregroundStyle(.white.opacity(0.75)).monospacedDigit() }
                            if item.url != nil || item.ask != nil { Image(systemName: item.url != nil ? "arrow.up.right" : "chevron.right").font(.system(size: 9.5, weight: .bold)).foregroundStyle(.white.opacity(0.35)) }
                        }
                        .padding(.vertical, 5).padding(.horizontal, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(item.url == nil && item.ask == nil)
                    if i < items.count - 1 { Divider().opacity(0.25).padding(.leading, 32) }
                }
            }
        }
    }

    private var actions: some View {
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
                    .padding(.horizontal, 11).frame(height: 28)
                    .background(Capsule().fill(tint.opacity(0.28)))
                    .overlay(Capsule().strokeBorder(tint.opacity(0.4), lineWidth: 1))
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
