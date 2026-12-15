import AppKit
import EventKit
import ShuaCrewCore
import SwiftUI

/// Shua's brain, visible: everything it knows about you on one living map. Pinch or use the buttons to zoom, drag to
/// move, search to light things up, click a node for the details (and to forget a memory). "Replay" grows the map
/// again in the order Shua learned it.
struct BrainPane: View {
    @ObservedObject var notch: NotchModel
    @ObservedObject private var memory = MemoryStore.shared
    @StateObject private var state = BrainState()
    @State private var zoom: CGFloat = 0.7
    @State private var pinch: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var drag: CGSize = .zero
    @State private var query = ""
    @State private var hovered: String?
    /// "This week" lights what Shua picked up in the last 7 days and shows the recap.
    @State private var thisWeek = false
    /// The canvas size, for fitting the map to it.
    @State private var area: CGSize = .zero
    @State private var fitted = false
    private static let legendWidth: CGFloat = 210

    var body: some View {
        let g = state.graph
        let week = g.week()
        let lit = thisWeek && query.isEmpty ? week.ids : g.matching(query)
        GeometryReader { geo in
            ZStack(alignment: .top) {
                TimelineView(.animation(minimumInterval: 1 / 60)) { ctx in
                    let now = ctx.date.timeIntervalSinceReferenceDate
                    Canvas { c, size in
                        draw(c, size: size, g: g, lit: lit, now: now)
                    } symbols: {
                        ForEach(BrainGraph.branches, id: \.name) { b in
                            Image(systemName: b.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).tag(b.name)
                        }
                        Image(systemName: "person.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).tag("you")
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 3).onChanged { drag = $0.translation }.onEnded { v in pan.width += v.translation.width; pan.height += v.translation.height; drag = .zero })
                .simultaneousGesture(MagnifyGesture().onChanged { pinch = $0.magnification }.onEnded { v in zoom = clamp(zoom * v.magnification); pinch = 1 })
                .onTapGesture(coordinateSpace: .local) { p in state.selected = hit(p, size: geo.size, g: g)?.id }
                .onContinuousHover { phase in
                    if case .active(let p) = phase { hovered = hit(p, size: geo.size, g: g)?.id } else { hovered = nil }
                }

                toolbar(g)
                    .padding(.top, 38).padding(.horizontal, 18)

                if !thisWeek {
                    HStack { legend(g).frame(width: Self.legendWidth); Spacer() }
                        .padding(.top, 86).padding(.leading, 18).padding(.bottom, 84)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }

                VStack { Spacer(); timeline }.padding(18)

                if thisWeek {
                    HStack { recap(week).frame(width: 270); Spacer() }
                        .padding(.top, 86).padding(.leading, 18)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }

                if let id = state.selected, let node = g.nodes.first(where: { $0.id == id }) {
                    HStack { Spacer(); detail(node).frame(width: 290) }
                        .padding(.top, 86).padding(.trailing, 18).padding(.bottom, 80)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .onAppear { area = geo.size; fitIfNeeded() }
            .onChange(of: geo.size) { _, s in area = s; fitted = false; fitIfNeeded() }
        }
        .onChange(of: state.graph.nodes.count) { _, _ in fitIfNeeded() }
        .background(
            ZStack {
                Color(red: 0.02, green: 0.02, blue: 0.05)
                RadialGradient(colors: [Theme.accent.opacity(0.2), .clear], center: UnitPoint(x: 0.58, y: 0.5), startRadius: 0, endRadius: 460)
            }
        )
        .animation(Theme.spring, value: state.selected)
        .onAppear { state.load(owner: Self.owner) }
        .onChange(of: memory.facts) { _, _ in state.load(owner: Self.owner) }
    }

    static var owner: String {
        let first = NSFullUserName().split(separator: " ").first.map(String.init)
        return first?.isEmpty == false ? first! : "You"
    }

    // MARK: drawing

    private var scale: CGFloat { zoom * pinch }

    private func screen(_ n: BrainGraph.Node, _ size: CGSize, now: Double) -> CGPoint {
        // A slow drift so the map breathes; each node on its own phase.
        let seed = Double(abs(n.id.hashValue % 1000)) / 1000 * 6.28
        let dx = n.id == "you" ? 0 : sin(now * 0.35 + seed) * 3.5
        let dy = n.id == "you" ? 0 : cos(now * 0.29 + seed * 1.3) * 3.5
        return CGPoint(x: size.width / 2 + pan.width + drag.width + (n.x + dx) * scale,
                       y: size.height / 2 + pan.height + drag.height + (n.y + dy) * scale)
    }

    private func draw(_ c: GraphicsContext, size: CGSize, g: BrainGraph, lit: Set<String>, now: Double) {
        let visible = state.visible(now: now)
        let pos = Dictionary(uniqueKeysWithValues: g.nodes.map { ($0.id, screen($0, size, now: now)) })
        let focus = state.selected ?? hovered
        let focusBranch = g.nodes.first { $0.id == focus }?.branch

        // Links: soft curves, brighter along the branch in focus.
        for e in g.edges {
            guard let a = pos[e.from], let b = pos[e.to], visible[e.to] != nil else { continue }
            let grow = visible[e.to] ?? 1
            let node = g.nodes.first { $0.id == e.to }
            let color = Self.color(node?.branch ?? "")
            let end = CGPoint(x: a.x + (b.x - a.x) * grow, y: a.y + (b.y - a.y) * grow)
            var path = Path()
            path.move(to: a)
            let mid = CGPoint(x: (a.x + end.x) / 2 + (end.y - a.y) * 0.08, y: (a.y + end.y) / 2 - (end.x - a.x) * 0.08)
            path.addQuadCurve(to: end, control: mid)
            let strong = focusBranch != nil && node?.branch == focusBranch
            c.stroke(path, with: .color(color.opacity(strong ? 0.6 : (node?.isHub == true ? 0.35 : 0.16))), lineWidth: (node?.isHub == true ? 1.6 : 0.9) * (strong ? 1.4 : 1))
        }

        // Nodes, hubs last so they sit on top.
        let order = g.nodes.sorted { ($0.isHub ? 1 : 0) < ($1.isHub ? 1 : 0) }
        for n in order {
            guard let grow = visible[n.id], let p = pos[n.id] else { continue }
            let color = n.id == "you" ? Theme.accent : Self.color(n.branch)
            let base: CGFloat = n.id == "you" ? 26 : n.isHub ? 17 : 5.5
            let isLit = lit.contains(n.id), isFocus = n.id == focus
            let born = state.bornAt[n.id].map { now - $0 } ?? 99
            let fresh = born < 1.6 || n.date.map { Date().timeIntervalSince($0) < 86_400 } == true
            let pulse = fresh ? 1 + 0.25 * sin(now * 4) : 1
            let r = base * max(0.6, scale) * CGFloat(easeOutBack(grow)) * (isFocus ? 1.25 : 1)
            // Glow.
            if n.isHub || isLit || isFocus || fresh {
                let glowR = r * (isLit ? 3.4 : 2.6) * pulse
                c.fill(Path(ellipseIn: CGRect(x: p.x - glowR, y: p.y - glowR, width: glowR * 2, height: glowR * 2)),
                       with: .radialGradient(Gradient(colors: [color.opacity(isLit ? 0.55 : 0.32), .clear]), center: p, startRadius: 0, endRadius: glowR))
            }
            let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            if n.isHub {
                c.fill(dot, with: .linearGradient(Gradient(colors: [color.opacity(0.95), color.opacity(0.55)]), startPoint: CGPoint(x: p.x, y: p.y - r), endPoint: CGPoint(x: p.x, y: p.y + r)))
                c.stroke(dot, with: .color(.white.opacity(0.35)), lineWidth: 0.8)
                if let sym = c.resolveSymbol(id: n.id == "you" ? "you" : n.branch) {
                    var s = c; s.opacity = grow; s.draw(sym, at: p)
                }
            } else {
                c.fill(dot, with: .color(color.opacity(lit.isEmpty || isLit ? 0.95 : 0.3)))
            }
            // Labels: hubs always, leaves when close enough, lit, or in focus.
            let showLabel = n.isHub || isLit || isFocus || scale > 1.15 || (focusBranch == n.branch && scale > 0.7)
            if showLabel {
                let text = Text(n.label)
                    .font(.system(size: n.isHub ? 12 : 10.5, weight: n.isHub ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(n.isHub || isFocus || isLit ? 0.95 : 0.62))
                var t = c; t.opacity = grow
                t.draw(text, at: CGPoint(x: p.x, y: p.y + r + (n.isHub ? 11 : 9)), anchor: .center)
            }
        }
    }

    private func easeOutBack(_ t: Double) -> Double {
        let c1 = 1.70158, c3 = c1 + 1, x = t - 1
        return t >= 1 ? 1 : 1 + c3 * x * x * x + c1 * x * x
    }

    private func hit(_ p: CGPoint, size: CGSize, g: BrainGraph) -> BrainGraph.Node? {
        let now = Date().timeIntervalSinceReferenceDate
        let visible = state.visible(now: now)
        return g.nodes.filter { visible[$0.id] != nil }
            .map { ($0, hypot(screen($0, size, now: now).x - p.x, screen($0, size, now: now).y - p.y)) }
            .filter { $0.1 < max(14, ($0.0.isHub ? 20 : 9) * scale) }
            .min { $0.1 < $1.1 }?.0
    }

    private func clamp(_ z: CGFloat) -> CGFloat { min(3, max(0.35, z)) }

    // MARK: fitting

    /// The space the map can use: below the toolbar, above the timeline, right of the list.
    private var mapRect: CGRect {
        let left: CGFloat = thisWeek ? 18 : Self.legendWidth + 30
        return CGRect(x: left, y: 86, width: max(200, area.width - left - 18), height: max(200, area.height - 86 - 84))
    }

    private func fitIfNeeded() {
        guard !fitted, area.width > 0, state.graph.nodes.count > 1 else { return }
        fitted = true
        fit()
    }

    /// Zoom and pan so every node shows, centred in the free space.
    private func fit() {
        let ns = state.graph.nodes
        guard area.width > 0, let minX = ns.map(\.x).min(), let maxX = ns.map(\.x).max(), let minY = ns.map(\.y).min(), let maxY = ns.map(\.y).max() else { return }
        let r = mapRect
        let w = CGFloat(maxX - minX) + 60, h = CGFloat(maxY - minY) + 60
        zoom = clamp(min(r.width / w, r.height / h) * 0.94)
        let cx = CGFloat(minX + maxX) / 2, cy = CGFloat(minY + maxY) / 2
        pan = CGSize(width: r.midX - area.width / 2 - cx * zoom, height: r.midY - area.height / 2 - cy * zoom)
    }

    /// Bring one node to the middle of the free space, a little closer.
    private func fly(to n: BrainGraph.Node) {
        let r = mapRect
        withAnimation(Theme.spring) {
            zoom = clamp(max(zoom, 1.1))
            pan = CGSize(width: r.midX - area.width / 2 - CGFloat(n.x) * zoom, height: r.midY - area.height / 2 - CGFloat(n.y) * zoom)
            state.selected = n.id
        }
    }

    /// What Shua knows, as a list: each branch with how many things are in it. Tap one to fly to it.
    private func legend(_ g: BrainGraph) -> some View {
        let hubs = g.nodes.filter { $0.isHub && $0.id != "you" }
        let counts = Dictionary(grouping: g.nodes.filter { !$0.isHub }, by: \.branch).mapValues(\.count)
        return VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text("What Shua knows").font(Theme.font(14, .semibold)).foregroundStyle(.white)
                Text("\(g.nodes.count - 1) things, all on this Mac").font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 8).padding(.bottom, 6)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(hubs.sorted { (counts[$0.branch] ?? 0) > (counts[$1.branch] ?? 0) }) { hub in
                        let on = state.selected == hub.id
                        Button { fly(to: hub) } label: {
                            HStack(spacing: 9) {
                                Tile(symbol: BrainGraph.branches.first { $0.name == hub.branch }?.symbol ?? "circle", color: Self.color(hub.branch), size: 22)
                                Text(hub.label).font(Theme.font(12.5, .medium)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(counts[hub.branch] ?? 0)").font(Theme.font(12, .semibold)).monospacedDigit().foregroundStyle(Self.color(hub.branch))
                            }
                            .padding(.horizontal, 8).frame(height: 34)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(on ? 0.1 : 0)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black.opacity(0.4)))
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.ultraThinMaterial).opacity(0.5))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.6))
        .fixedSize(horizontal: false, vertical: true)
    }

    static func color(_ branch: String) -> Color {
        switch branch {
        case "Memories": Color(red: 1, green: 0.42, blue: 0.62)
        case "People": Color(red: 1, green: 0.66, blue: 0.3)
        case "Projects": Color(red: 0.36, green: 0.62, blue: 1)
        case "Working on": Color(red: 0.98, green: 0.84, blue: 0.3)
        case "Apps": Color(red: 0.45, green: 0.85, blue: 0.95)
        case "Learning": Color(red: 0.62, green: 0.52, blue: 1)
        case "Chats": Color(red: 0.4, green: 0.88, blue: 0.55)
        case "Reminders": Color(red: 1, green: 0.38, blue: 0.35)
        case "Dock": Color(red: 0.3, green: 0.85, blue: 0.85)
        case "This Mac": Color(white: 0.7)
        case "Connected apps": Color(red: 0.55, green: 0.75, blue: 1)
        case "Calendar": Color(red: 1, green: 0.5, blue: 0.45)
        default: Theme.accent
        }
    }

    // MARK: chrome

    private func toolbar(_ g: BrainGraph) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                TextField("Search Shua's brain", text: $query).textFieldStyle(.plain).frame(width: 190)
                if !query.isEmpty {
                    Text("\(g.matching(query).count)").font(Theme.font(11, .semibold)).foregroundStyle(.white.opacity(0.5)).monospacedDigit()
                }
            }
            .padding(.horizontal, 11).frame(height: 30)
            .background(Capsule().fill(.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 0.6))
            Spacer()
            Text("\(g.nodes.count - 1) things known").font(Theme.font(11.5, .medium)).foregroundStyle(.white.opacity(0.5))
            HStack(spacing: 6) {
                IconButton(symbol: "minus", help: "Zoom out") { withAnimation(Theme.spring) { zoom = clamp(zoom / 1.25) } }
                IconButton(symbol: "plus", help: "Zoom in") { withAnimation(Theme.spring) { zoom = clamp(zoom * 1.25) } }
                IconButton(symbol: "scope", help: "Fit the whole map") { withAnimation(Theme.spring) { fit() } }
                IconButton(symbol: "arrow.clockwise", help: "Read everything again") { state.load(owner: Self.owner) }
            }
        }
    }

    private var timeline: some View {
        HStack(spacing: 12) {
            Button { state.replay() } label: {
                Label(state.replaying ? "Growing…" : "Replay growth", systemImage: state.replaying ? "leaf.fill" : "play.fill")
                    .font(Theme.font(12, .semibold)).padding(.horizontal, 12).frame(height: 30)
                    .background(Capsule().fill(Theme.accent.opacity(0.3)))
                    .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.5), lineWidth: 0.8))
            }
            .buttonStyle(PressStyle())
            .disabled(state.replaying)
            Button { withAnimation(Theme.spring) { thisWeek.toggle() } } label: {
                Label("This week", systemImage: "calendar.badge.clock")
                    .font(Theme.font(12, .semibold)).padding(.horizontal, 12).frame(height: 30)
                    .background(Capsule().fill(thisWeek ? Theme.accent.opacity(0.45) : .white.opacity(0.08)))
                    .overlay(Capsule().strokeBorder(thisWeek ? Theme.accent.opacity(0.7) : .white.opacity(0.12), lineWidth: 0.8))
            }
            .buttonStyle(PressStyle())
            GlassSlider(value: Binding(get: { state.cutoff }, set: { state.scrub(to: $0) }), in: 0...1)
            Text(state.cutoffLabel).font(Theme.font(11.5, .medium)).foregroundStyle(.white.opacity(0.6)).monospacedDigit().frame(width: 110, alignment: .trailing)
        }
        .padding(.horizontal, 14).frame(height: 46)
        .background(Capsule().fill(.black.opacity(0.35)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 0.6))
    }

    /// The week in one card: how much Shua picked up, per branch, the newest few, and a button for a spoken recap.
    private func recap(_ w: BrainGraph.Week) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(w.total)").font(Theme.font(30, .bold)).foregroundStyle(.white).monospacedDigit()
                Text(w.total == 1 ? "new thing this week" : "new things this week").font(Theme.font(12.5, .medium)).foregroundStyle(.white.opacity(0.6))
                Spacer()
                Button { withAnimation(Theme.spring) { thisWeek = false } } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.5)) }.buttonStyle(.plain)
            }
            if w.total == 0 {
                Text("Quiet week. Ask Shua something and it shows up here.").font(Theme.font(12)).foregroundStyle(.white.opacity(0.6))
            } else {
                ForEach(w.counts, id: \.branch) { c in
                    HStack(spacing: 8) {
                        Tile(symbol: BrainGraph.branches.first { $0.name == c.branch }?.symbol ?? "circle", color: Self.color(c.branch), size: 20)
                        Text(c.branch).font(Theme.font(12, .medium)).foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Text("\(c.count)").font(Theme.font(12, .semibold)).foregroundStyle(Self.color(c.branch)).monospacedDigit()
                    }
                }
                Divider().overlay(.white.opacity(0.1))
                ForEach(w.newest) { n in
                    Button { state.selected = n.id } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Self.color(n.branch)).frame(width: 5, height: 5)
                            Text(n.label).font(Theme.font(11.5)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                            Spacer(minLength: 0)
                            if let d = n.date { Text(d.formatted(.relative(presentation: .named))).font(Theme.font(10)).foregroundStyle(.white.opacity(0.4)) }
                        }
                    }.buttonStyle(.plain)
                }
                Button("Recap my week") {
                    notch.submit("Recap my week in a few sentences from what you know: what I asked you about, what I learned, the projects I worked on and what's coming up. End with one thing worth doing next week.")
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.6))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
    }

    private func detail(_ n: BrainGraph.Node) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Tile(symbol: BrainGraph.branches.first { $0.name == n.branch }?.symbol ?? "person.fill", color: Self.color(n.branch), size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(n.isHub ? n.label : n.branch).font(Theme.font(11.5, .semibold)).foregroundStyle(Self.color(n.branch))
                    if let d = n.date { Text(d.formatted(date: .abbreviated, time: .shortened)).font(Theme.font(10.5)).foregroundStyle(.white.opacity(0.45)) }
                }
                Spacer()
                Button { state.selected = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.5)) }.buttonStyle(.plain)
            }
            ScrollView {
                Text(n.detail).font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.88)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: 220)
            HStack(spacing: 6) {
                if n.id != "you" {
                    Button("Ask Shua") { notch.submit("Tell me what you know about this, and anything useful I should do with it: \(n.isHub ? n.label : n.detail)") }
                }
                if n.branch == "Memories" && !n.isHub {
                    Button("Forget", role: .destructive) { memory.forget(n.detail); state.selected = nil }
                }
                if n.branch == "Projects" && !n.isHub, let path = n.detail.components(separatedBy: ",").first {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: (path as NSString).expandingTildeInPath)]) }
                }
            }
            .controlSize(.small)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.ultraThinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.6))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
    }
}

/// The graph, read from disk, plus the growth timeline: which nodes are shown, and when each one appeared.
@MainActor
final class BrainState: ObservableObject {
    @Published var graph = BrainGraph()
    @Published var selected: String?
    @Published var cutoff: Double = 1
    @Published var replaying = false
    private(set) var bornAt: [String: Double] = [:]
    private var range: (Date, Date) = (Date(), Date())

    func load(owner: String) {
        var s = BrainGraph.Sources()
        s.owner = owner
        s.memory = MemoryStore.shared.facts
        s.memoryDate = Self.modified(MemoryStore.file)
        s.profile = (try? String(contentsOf: MacProfile.file, encoding: .utf8)) ?? ""
        s.profileDate = Self.modified(MacProfile.file.path)
        s.chats = ChatHistory.shared.items.map { ($0.asked, $0.reply, $0.date) }
        s.learning = Self.learning()
        s.dock = DockControl.profiles().map { ($0.name, $0.apps.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }) }
        s.reminders = Self.reminders()
        if let data = FileManager.default.contents(atPath: NSHomeDirectory() + "/.shuacrew/connectors.json"),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            s.connectors = (json["servers"] as? [[String: Any]] ?? []).map { ($0["name"] as? String ?? "?", $0["status"] as? String ?? "", $0["tools"] as? Int ?? 0) }
            s.connectorsDate = (json["at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        }
        s.events = Self.events()
        let g = BrainGraph.build(s)
        let known = Set(graph.nodes.map { $0.id })
        let now = Date().timeIntervalSinceReferenceDate
        // New nodes grow in with a quick ripple outwards.
        var i = 0
        for n in g.nodes {
            if !known.contains(n.id) { bornAt[n.id] = now + Double(i) * 0.006 }
            i += 1
        }
        graph = g
        let dates = g.nodes.compactMap(\.date)
        range = (dates.min() ?? Date().addingTimeInterval(-86_400), Date())
    }

    /// Each visible node with how far it has grown (0…1).
    func visible(now: Double) -> [String: Double] {
        let cut = range.0.addingTimeInterval(range.1.timeIntervalSince(range.0) * cutoff)
        var out: [String: Double] = [:]
        for n in graph.nodes {
            // At "Now" everything shows, upcoming calendar events included (their dates are in the future).
            if cutoff < 0.999, let d = n.date, d > cut, n.id != "you" { continue }
            let born = bornAt[n.id] ?? 0
            out[n.id] = now < born ? nil : min(1, (now - born) / 0.55)
        }
        // A hub stays while any of its leaves shows.
        return out
    }

    func scrub(to value: Double) {
        let before = visibleIDs
        cutoff = value
        let now = Date().timeIntervalSinceReferenceDate
        for id in visibleIDs.subtracting(before) { bornAt[id] = now }
    }

    private var visibleIDs: Set<String> { Set(visible(now: .greatestFiniteMagnitude).keys) }

    var cutoffLabel: String {
        if cutoff >= 0.999 { return "Now" }
        let d = range.0.addingTimeInterval(range.1.timeIntervalSince(range.0) * cutoff)
        return d.formatted(date: .abbreviated, time: .omitted)
    }

    /// Grows the whole map again, oldest knowledge first, over about six seconds.
    func replay() {
        replaying = true
        cutoff = 0
        bornAt = bornAt.mapValues { _ in .greatestFiniteMagnitude }
        let now = Date().timeIntervalSinceReferenceDate
        bornAt["you"] = now
        for n in graph.nodes where n.date == nil { bornAt[n.id] = now + 0.2 }
        Task { @MainActor in
            for step in 1...120 {
                try? await Task.sleep(for: .milliseconds(50))
                scrub(to: Double(step) / 120)
            }
            replaying = false
        }
    }

    private static func modified(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    private static func learning() -> [(path: String, lessons: [(title: String, done: Bool, date: Date?)], started: Date?)] {
        guard let data = FileManager.default.contents(atPath: NSHomeDirectory() + "/.shuacrew/learning.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let paths = json["paths"] as? [[String: Any]] else { return [] }
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return paths.map { p in
            let lessons = (p["lessons"] as? [[String: Any]] ?? []).map { l in
                (title: l["title"] as? String ?? "", done: l["done"] as? Bool ?? false, date: (l["at"] as? String).flatMap(iso.date))
            }
            return (path: p["goal"] as? String ?? "Learning", lessons: lessons, started: (p["started"] as? String).flatMap(iso.date))
        }
    }

    private static let store = EKEventStore()
    private static func events() -> [(title: String, date: Date, calendar: String)] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let now = Date(), end = Calendar.current.date(byAdding: .day, value: 14, to: now)!
        return store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .map { ($0.title ?? "Event", $0.startDate, $0.calendar?.title ?? "") }
    }

    private static func reminders() -> [(text: String, date: Date)] {
        guard let data = FileManager.default.contents(atPath: Proactive.file) else { return [] }
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return ((try? d.decode([Proactive.Reminder].self, from: data)) ?? []).map { ($0.text, $0.at) }
    }
}
