import Foundation

/// Everything Shua knows, as one map: you in the middle, a branch for each kind of knowledge, a node for each thing.
/// Built only from what's already stored on this Mac (memory, the Mac profile, chats, learning, Dock profiles,
/// reminders), so nothing new is collected for it.
public struct BrainGraph: Equatable {
    public struct Node: Identifiable, Equatable {
        public let id: String
        public let label: String
        public let branch: String
        public let detail: String
        public let date: Date?
        public let isHub: Bool
        public var x: Double = 0
        public var y: Double = 0
    }

    public struct Branch: Equatable {
        public let name: String
        public let symbol: String
        public let source: String
    }

    public var nodes: [Node] = []
    public init(nodes: [Node] = []) { self.nodes = nodes }
    /// Every leaf joins its hub; every hub joins the centre.
    public var edges: [(from: String, to: String)] { nodes.filter { $0.id != "you" }.map { ($0.isHub ? "you" : "hub:" + $0.branch, $0.id) } }

    public static func == (a: BrainGraph, b: BrainGraph) -> Bool { a.nodes == b.nodes }

    public struct Sources {
        public var memory: [String] = []
        public var memoryDate: Date?
        public var profile = ""
        public var profileDate: Date?
        public var chats: [(asked: String, reply: String, date: Date)] = []
        public var learning: [(path: String, lessons: [(title: String, done: Bool, date: Date?)], started: Date?)] = []
        public var dock: [(name: String, apps: [String])] = []
        public var reminders: [(text: String, date: Date)] = []
        /// The claude.ai apps and other servers the brain really connected to (name, state, how many tools).
        public var connectors: [(name: String, status: String, tools: Int)] = []
        public var connectorsDate: Date?
        /// Upcoming events from the Mac's calendars.
        public var events: [(title: String, date: Date, calendar: String)] = []
        public var owner = "You"
        public init() {}
    }

    public static let branches: [Branch] = [
        Branch(name: "Memories", symbol: "sparkles", source: "~/.shuacrew/memory.md"),
        Branch(name: "People", symbol: "person.2.fill", source: "Contacts, via ~/.shuacrew/mac-profile.md"),
        Branch(name: "Projects", symbol: "hammer.fill", source: "~/.shuacrew/mac-profile.md"),
        Branch(name: "Working on", symbol: "scope", source: "~/.shuacrew/mac-profile.md"),
        Branch(name: "Apps", symbol: "square.grid.2x2.fill", source: "~/.shuacrew/mac-profile.md"),
        Branch(name: "Learning", symbol: "graduationcap.fill", source: "~/.shuacrew/learning.json"),
        Branch(name: "Chats", symbol: "bubble.left.and.bubble.right.fill", source: "~/.shuacrew/history.json"),
        Branch(name: "Reminders", symbol: "bell.fill", source: "~/.shuacrew/reminders.json"),
        Branch(name: "Dock", symbol: "dock.rectangle", source: "~/.shuacrew/dock-profiles.json"),
        Branch(name: "This Mac", symbol: "laptopcomputer", source: "~/.shuacrew/mac-profile.md"),
        Branch(name: "Connected apps", symbol: "link", source: "the brain's live connections (~/.shuacrew/connectors.json)"),
        Branch(name: "Calendar", symbol: "calendar", source: "the Mac's calendars"),
    ]

    /// The profile's "## Section" bullets (nested bullets included, without their dashes).
    public static func sections(_ profile: String) -> [String: [String]] {
        var out: [String: [String]] = [:], current = ""
        for raw in profile.components(separatedBy: .newlines) {
            if raw.hasPrefix("## ") { current = String(raw.dropFirst(3)).trimmingCharacters(in: .whitespaces); continue }
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !current.isEmpty, line.hasPrefix("- ") else { continue }
            out[current, default: []].append(String(line.dropFirst(2)))
        }
        return out
    }

    public static func build(_ s: Sources) -> BrainGraph {
        var leaves: [String: [Node]] = [:]
        func add(_ branch: String, _ label: String, _ detail: String, _ date: Date?) {
            let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            var list = leaves[branch, default: []]
            let id = "\(branch):\(list.count):\(clean.prefix(40))"
            list.append(Node(id: id, label: short(clean), branch: branch, detail: detail, date: date, isHub: false))
            leaves[branch] = list
        }

        for fact in s.memory { add("Memories", fact, fact, s.memoryDate) }

        let sec = sections(s.profile)
        for line in sec["People"] ?? [] {
            guard let eg = line.range(of: "e.g. ") else { continue }
            for name in line[eg.upperBound...].split(separator: ",").prefix(16) {
                let n = name.trimmingCharacters(in: CharacterSet(charactersIn: " .…"))
                if !n.isEmpty, !n.lowercased().hasPrefix("and ") { add("People", n, "\(n), one of your contacts.", s.profileDate) }
            }
        }
        for line in sec["Folders & projects"] ?? [] where line.hasPrefix("~/") && line.contains("(") && !line.contains("items") {
            let path = String(line[..<(line.firstIndex(of: "(") ?? line.endIndex)]).trimmingCharacters(in: .whitespaces)
            let inside = line.split(separator: "(").last.map { String($0.prefix { $0 != ")" }) } ?? ""
            let when = day(Substring(inside))
            add("Projects", (path as NSString).lastPathComponent, "\(path), a code project (last touched \(inside.isEmpty ? "recently" : inside)).", when ?? s.profileDate)
            if (leaves["Projects"]?.count ?? 0) >= 18 { break }
        }
        for line in (sec["What you're working on"] ?? []).prefix(12) { add("Working on", line, line, s.profileDate) }
        for line in sec["Apps"] ?? [] where line.hasPrefix("In the Dock") {
            let list = line[(line.firstIndex(of: ":").map { line.index(after: $0) } ?? line.startIndex)...]
            for app in list.split(separator: ",").prefix(16) { add("Apps", String(app), "\(app.trimmingCharacters(in: .whitespaces)), one of your everyday apps.", s.profileDate) }
        }
        for path in s.learning {
            let done = path.lessons.filter(\.done).count
            add("Learning", path.path, "\(path.path): \(done) of \(path.lessons.count) lessons done. Next: \(path.lessons.first { !$0.done }?.title ?? "finished").", path.started)
            for lesson in path.lessons where lesson.done { add("Learning", lesson.title, "Lesson done: \(lesson.title) (\(path.path)).", lesson.date ?? path.started) }
        }
        for chat in s.chats.suffix(24) { add("Chats", chat.asked, "You asked: \(chat.asked)\n\nShua: \(chat.reply.prefix(600))", chat.date) }
        for r in s.reminders.prefix(12) { add("Reminders", r.text, "Reminder: \(r.text)", r.date) }
        for c in s.connectors where c.status == "connected" { // apps that still need signing in aren't known yet
            let state = c.status == "connected" ? "Connected" : c.status.capitalized
            add("Connected apps", c.name, "\(c.name): \(state)\(c.tools > 0 ? ", \(c.tools) tools" : ""). Shua reads it on its own and asks before sending, changing or deleting anything.", s.connectorsDate)
        }
        for e in s.events.prefix(14) { add("Calendar", e.title, "\(e.title)\n\(e.date.formatted(date: .abbreviated, time: .shortened)) · \(e.calendar)", e.date) }
        for d in s.dock { add("Dock", d.name, "Dock profile “\(d.name)”: \(d.apps.joined(separator: ", ")).", nil) }
        for line in (sec["This Mac"] ?? []).prefix(8) { add("This Mac", line.components(separatedBy: ",").first ?? line, line, s.profileDate) }

        var nodes = [Node(id: "you", label: s.owner, branch: "", detail: "You, at the centre of everything Shua knows.", date: nil, isHub: true)]
        let present = branches.filter { !(leaves[$0.name] ?? []).isEmpty }
        for (i, b) in present.enumerated() {
            let angle = Double(i) / Double(max(present.count, 1)) * 2 * .pi - .pi / 2
            let hubR = 230.0
            let hx = cos(angle) * hubR, hy = sin(angle) * hubR
            let kids = leaves[b.name] ?? []
            let earliest = kids.compactMap(\.date).min()
            nodes.append(Node(id: "hub:" + b.name, label: b.name, branch: b.name, detail: "\(kids.count) thing\(kids.count == 1 ? "" : "s") from \(b.source).", date: earliest, isHub: true, x: hx, y: hy))
            // Leaves fan out beyond their hub on a widening arc, in rings so they never pile up.
            let perRing = 9
            for (j, var leaf) in kids.enumerated() {
                let ring = j / perRing, slot = j % perRing
                let inRing = min(perRing, kids.count - ring * perRing)
                let spread = min(1.25, 0.16 * Double(inRing))
                let a = angle + (inRing == 1 ? 0 : (Double(slot) / Double(inRing - 1) - 0.5) * spread)
                let r = 105.0 + Double(ring) * 62 + (slot.isMultiple(of: 2) ? 0 : 18)
                leaf.x = hx + cos(a) * r
                leaf.y = hy + sin(a) * r
                nodes.append(leaf)
            }
        }
        return BrainGraph(nodes: nodes)
    }

    static func short(_ s: String) -> String {
        let one = s.components(separatedBy: .newlines).first ?? s
        return one.count > 34 ? String(one.prefix(32)).trimmingCharacters(in: .whitespaces) + "…" : one
    }

    static func day(_ s: Substring) -> Date? {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .current
        return f.date(from: String(s))
    }

    /// "This week": what Shua picked up in the 7 days before `now` — chats, lessons, projects touched, reminders set,
    /// meetings had. Memories, apps and the Mac's details share one file date, so they aren't counted as new.
    public struct Week: Equatable {
        public var ids: Set<String> = []
        /// Per branch, most first.
        public var counts: [(branch: String, count: Int)] = []
        /// A few of the newest, for the recap.
        public var newest: [Node] = []
        public var total: Int { ids.count }
        public static func == (a: Week, b: Week) -> Bool { a.ids == b.ids }
    }

    public func week(now: Date = Date()) -> Week {
        let start = now.addingTimeInterval(-7 * 86_400)
        let dated: Set<String> = ["Chats", "Learning", "Projects", "Reminders", "Calendar"]
        let fresh = nodes.filter { !$0.isHub && dated.contains($0.branch) && ($0.date.map { $0 >= start && $0 <= now } ?? false) }
        var w = Week()
        w.ids = Set(fresh.map(\.id))
        let grouped = Dictionary(grouping: fresh, by: \.branch)
        w.counts = grouped.map { ($0.key, $0.value.count) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.branch < $1.branch }
        w.newest = Array(fresh.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.prefix(5))
        return w
    }

    /// Nodes matching a search (label or detail), for highlighting.
    public func matching(_ query: String) -> Set<String> {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        return Set(nodes.filter { $0.label.lowercased().contains(q) || $0.detail.lowercased().contains(q) }.map(\.id))
    }
}
