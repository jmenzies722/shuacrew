import Foundation

/// The plan Shua shows before a longer job: you can strike a step out or move one up before it starts.
public struct PlanEdit: Equatable, Sendable {
    public struct Step: Equatable, Sendable, Identifiable {
        public var id: Int
        public var text: String
        public var on = true
    }
    public var steps: [Step]
    /// Seconds an untouched plan waits before it starts by itself.
    public static let countdown: Double = 8

    public init(_ texts: [String]) { steps = texts.enumerated().map { Step(id: $0.offset, text: $0.element) } }

    public mutating func toggle(_ id: Int) { if let i = steps.firstIndex(where: { $0.id == id }) { steps[i].on.toggle() } }
    public mutating func moveUp(_ id: Int) { if let i = steps.firstIndex(where: { $0.id == id }), i > 0 { steps.swapAt(i, i - 1) } }
    /// What goes back to Shua: the steps still on, in your order.
    public var result: [String] { steps.filter(\.on).map(\.text) }
    public var changed: Bool { steps.contains { !$0.on } || steps.map(\.id) != steps.map(\.id).sorted() }
    public var summary: String {
        let n = result.count
        return n == steps.count ? "\(n) steps" : "\(n) of \(steps.count) steps"
    }
}

/// What Shua saw while you showed it how you do something. It keeps which app, what you clicked (its name, never
/// the content around it), the shortcuts you pressed, and how much you typed (never what).
public struct TeachLog: Equatable, Sendable {
    public enum Event: Equatable, Sendable {
        case app(String)
        case click(label: String, role: String)
        case shortcut(String)
        case typed(Int)
    }
    public private(set) var steps: [String] = []
    private var app = ""
    private var typed = 0
    private var skipping = false
    public static let limit = 60
    public init() {}

    public var full: Bool { steps.count >= Self.limit }

    public mutating func add(_ e: Event) {
        switch e {
        case .app(let name):
            flushTyped()
            // Password managers, mail and chat for work: nothing in them is recorded, only that you went there.
            skipping = Rewind.privateApps.contains(name)
            guard name != app, !name.isEmpty else { return }
            app = name
            push(skipping ? "Switched to \(name) (private: nothing there was recorded)" : "Switched to \(name)")
        case .click(let label, let role):
            guard !skipping else { return }
            flushTyped()
            let name = label.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            guard !Rewind.looksSecret(name) else { push("In \(app): clicked something (name hidden)"); return }
            let what = name.isEmpty ? "a \(role.isEmpty ? "spot" : role)" : "“\(String(name.prefix(60)))”\(role.isEmpty ? "" : " (\(role))")"
            push("In \(app.isEmpty ? "the front app" : app): clicked \(what)")
        case .shortcut(let keys):
            guard !skipping else { return }
            flushTyped()
            push("Pressed \(keys)")
        case .typed(let n):
            guard !skipping else { return }
            typed += n
        }
    }

    /// Call when the lesson ends, so typing at the very end is counted.
    public mutating func finish() { flushTyped() }

    private mutating func flushTyped() {
        guard typed > 0 else { return }
        push("Typed \(typed) character\(typed == 1 ? "" : "s")")
        typed = 0
    }

    private mutating func push(_ s: String) {
        guard steps.count < Self.limit, steps.last != s else { return }
        steps.append(s)
    }

    /// A short name for an accessibility role ("AXButton" → "button").
    public static func role(_ ax: String) -> String {
        let known = ["AXButton": "button", "AXMenuItem": "menu item", "AXMenuBarItem": "menu", "AXTextField": "field", "AXTextArea": "text area", "AXCheckBox": "checkbox",
                     "AXRadioButton": "option", "AXPopUpButton": "pop-up", "AXLink": "link", "AXRow": "row", "AXCell": "cell", "AXTab": "tab", "AXImage": "image", "AXStaticText": "text"]
        return known[ax] ?? ""
    }

    /// A shortcut as you'd read it: ⌃⌥⇧⌘ then the key.
    public static func keys(control: Bool, option: Bool, shift: Bool, command: Bool, key: String) -> String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + key.uppercased()
    }
}

/// Days you used Shua, and what that has earned.
public struct Streaks: Codable, Equatable, Sendable {
    public var days: [String] = []
    public var asks = 0
    public var won: [String] = []
    public init() {}

    /// Counts a day once; returns true the first time today is seen.
    @discardableResult public mutating func mark(_ day: String) -> Bool {
        guard !days.contains(day) else { return false }
        days.append(day)
        days.sort()
        if days.count > 800 { days.removeFirst(days.count - 800) }
        return true
    }

    private static func date(_ s: String) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
    private static func gap(_ a: String, _ b: String) -> Int? {
        guard let x = date(a), let y = date(b) else { return nil }
        return Int((y.timeIntervalSince(x) / 86_400).rounded())
    }

    /// Days in a row ending today (or yesterday: today may not have started yet).
    public func current(today: String) -> Int {
        guard let last = days.last, let g = Self.gap(last, today), g <= 1 else { return 0 }
        var n = 1
        for i in stride(from: days.count - 1, to: 0, by: -1) { if Self.gap(days[i - 1], days[i]) == 1 { n += 1 } else { break } }
        return n
    }
    public var best: Int {
        var best = days.isEmpty ? 0 : 1, run = 1
        for i in days.indices.dropFirst() { run = Self.gap(days[i - 1], days[i]) == 1 ? run + 1 : 1; best = max(best, run) }
        return best
    }
}

public struct Trophy: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String
    public var symbol: String

    public static let all: [Trophy] = [
        Trophy(id: "first", title: "First day", detail: "You and Shua got started", symbol: "sparkle"),
        Trophy(id: "three", title: "Three in a row", detail: "Three days running", symbol: "flame.fill"),
        Trophy(id: "week", title: "A full week", detail: "Seven days in a row", symbol: "calendar"),
        Trophy(id: "month", title: "Thirty-day streak", detail: "A month without a gap", symbol: "crown.fill"),
        Trophy(id: "asks100", title: "100 asks", detail: "A hundred things asked or done", symbol: "bubble.left.and.bubble.right.fill"),
        Trophy(id: "asks500", title: "500 asks", detail: "Shua is part of the routine", symbol: "bolt.heart.fill"),
        Trophy(id: "teacher", title: "Teacher", detail: "You taught Shua a skill", symbol: "graduationcap.fill"),
        Trophy(id: "scholar", title: "Scholar", detail: "Seven evening drills", symbol: "book.fill"),
        Trophy(id: "nightshift", title: "Night shift", detail: "Shua worked while you slept", symbol: "moon.stars.fill"),
    ]

    public static func earned(best: Int, days: Int, asks: Int, skills: Int, drills: Int, nights: Int) -> [Trophy] {
        all.filter { t in
            switch t.id {
            case "first": days >= 1
            case "three": best >= 3
            case "week": best >= 7
            case "month": best >= 30
            case "asks100": asks >= 100
            case "asks500": asks >= 500
            case "teacher": skills >= 1
            case "scholar": drills >= 7
            case "nightshift": nights >= 1
            default: false
            }
        }
    }
}

/// The notch as a small pet: left alone, its eyes follow your pointer, wander when bored, and close when it dozes.
public enum Pet: Equatable, Sendable {
    case watching, bored, asleep

    /// From how long the pointer has been still.
    public static func state(idle seconds: Double) -> Pet { seconds >= 300 ? .asleep : seconds >= 45 ? .bored : .watching }

    /// Where the eyes look (-1 far left … 1 far right) for a pointer at x, with the notch centred at `mid`.
    public static func look(pointerX x: Double, mid: Double, reach: Double) -> Double {
        guard reach > 0 else { return 0 }
        let raw = max(-1, min(1, (x - mid) / reach))
        return (raw * 10).rounded() / 10 // tenths: small pointer moves don't redraw the face
    }

    /// A bored pet glances around: left, centre, right, centre, on a slow loop.
    public static func wander(at seconds: Double) -> Double { [0, -0.8, 0, 0, 0.8, 0][Int(seconds / 2.5) % 6] }
}

/// Music to match what you're doing.
public enum WorkKind: String, Sendable, CaseIterable {
    case deep, admin, creative, lateNight, meeting, other

    static let deepApps: Set<String> = ["Xcode", "Code", "Visual Studio Code", "Cursor", "Zed", "Terminal", "iTerm2", "Ghostty", "Warp", "Nova", "Sublime Text", "IntelliJ IDEA", "PyCharm", "Claude", "Obsidian", "Pages", "Scrivener", "Ulysses", "iA Writer"]
    static let adminApps: Set<String> = ["Mail", "Calendar", "Reminders", "Notes", "Finder", "Numbers", "Microsoft Excel", "Microsoft Outlook", "Preview", "Messages", "System Settings", "Safari", "Google Chrome", "Arc"]
    static let creativeApps: Set<String> = ["Figma", "Sketch", "Photoshop", "Adobe Photoshop 2025", "Illustrator", "Final Cut Pro", "Logic Pro", "GarageBand", "Pixelmator Pro", "Affinity Designer 2", "Blender", "Keynote", "Procreate", "DaVinci Resolve"]
    static let meetingApps: Set<String> = ["FaceTime", "zoom.us", "Zoom", "Microsoft Teams", "Google Meet", "Webex", "Slack Huddle"]

    public static func pick(app: String, hour: Int) -> WorkKind {
        if meetingApps.contains(app) { return .meeting }
        if hour >= 22 || hour < 5 { return .lateNight }
        if deepApps.contains(app) { return .deep }
        if creativeApps.contains(app) { return .creative }
        if adminApps.contains(app) { return .admin }
        return .other
    }

    /// The kind of the last few minutes: whichever app kind you spent most samples in (a meeting wins outright).
    public static func settled(_ recent: [WorkKind]) -> WorkKind {
        if recent.suffix(2).contains(.meeting) { return .meeting }
        let counts = Dictionary(grouping: recent.filter { $0 != .other }, by: { $0 }).mapValues(\.count)
        return counts.max { $0.value != $1.value ? $0.value < $1.value : $0.key.rawValue > $1.key.rawValue }?.key ?? .other
    }

    public var title: String {
        switch self {
        case .deep: "Deep work"; case .admin: "Admin"; case .creative: "Creative"; case .lateNight: "Late night"; case .meeting: "Meeting"; case .other: "Anything"
        }
    }
    /// What to ask the music app for when you haven't picked a playlist for this kind.
    public var search: String {
        switch self {
        case .deep: "deep focus instrumental"; case .admin: "upbeat acoustic"; case .creative: "creative flow electronic"
        case .lateNight: "late night lo-fi"; case .meeting, .other: "chill instrumental"
        }
    }
}
