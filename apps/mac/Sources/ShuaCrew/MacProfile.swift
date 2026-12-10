import AppKit
import Contacts
import EventKit

/// Learns this Mac so Shua starts every conversation already knowing it: your apps, folders and projects, what you've
/// been working on, your calendars and lists, your tools, defaults and settings. Written to ~/.shuacrew/mac-profile.md
/// (only you can read it) and read by the brain at the start of each conversation. Uses only what you've allowed:
/// it never asks for a permission on its own.
@MainActor
final class MacProfile: ObservableObject {
    static let shared = MacProfile()
    static let file = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".shuacrew/mac-profile.md")

    struct Step: Identifiable, Equatable {
        let id: String
        let title: String
        let symbol: String
        var state: State = .waiting
        var found = ""
        enum State { case waiting, working, done, skipped }
    }

    @Published private(set) var steps: [Step] = MacProfile.plan
    @Published private(set) var running = false
    @Published private(set) var learned: Date? = (try? MacProfile.file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    /// Counted from the saved profile at launch, so Home shows what Shua really knows before the next learn.
    @Published private(set) var facts = ((try? String(contentsOf: MacProfile.file, encoding: .utf8)) ?? "").split(separator: "\n").filter { $0.hasPrefix("- ") }.count
    /// Told when a fresh profile is written (the brain starts a new conversation so it's used straight away).
    var onLearned: () -> Void = {}

    static let plan: [Step] = [
        Step(id: "system", title: "This Mac", symbol: "laptopcomputer"),
        Step(id: "apps", title: "Apps", symbol: "square.grid.3x3.fill"),
        Step(id: "folders", title: "Folders & projects", symbol: "folder.fill"),
        Step(id: "recent", title: "What you're working on", symbol: "clock.fill"),
        Step(id: "calendar", title: "Calendars & lists", symbol: "calendar"),
        Step(id: "people", title: "People", symbol: "person.2.fill"),
        Step(id: "tools", title: "Developer tools", symbol: "hammer.fill"),
        Step(id: "shortcuts", title: "Shortcuts", symbol: "square.stack.3d.up.fill"),
        Step(id: "defaults", title: "Defaults & settings", symbol: "gearshape.2.fill"),
    ]

    var progress: Double {
        let finished = steps.filter { $0.state == .done || $0.state == .skipped }.count
        return Double(finished) / Double(max(steps.count, 1))
    }

    /// Learn again if it's never been done or is more than a week old.
    func learnIfStale() {
        if let learned, Date().timeIntervalSince(learned) < 7 * 86_400 { return }
        learn()
    }

    func learn() {
        guard !running else { return }
        running = true
        steps = Self.plan
        facts = 0
        Task {
            var sections: [String] = []
            for step in Self.plan {
                mark(step.id, .working)
                try? await Task.sleep(for: .milliseconds(260)) // let each step be seen
                let (text, found) = await Task.detached(priority: .utility) { Self.gather(step.id) }.value
                if text.isEmpty { mark(step.id, .skipped, found.isEmpty ? "Not allowed yet" : found) }
                else { sections.append("## \(step.title)\n\(text)"); mark(step.id, .done, found) }
            }
            let stamp = ISO8601DateFormatter().string(from: Date())
            let doc = "# This Mac (learned \(stamp))\n\n" + sections.joined(separator: "\n\n") + "\n"
            try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? doc.write(to: Self.file, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
            learned = Date()
            running = false
            Log.line("mac profile learned: \(doc.count) chars, \(facts) facts")
            onLearned()
        }
    }

    private func mark(_ id: String, _ state: Step.State, _ found: String = "") {
        guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[i].state = state
        if !found.isEmpty { steps[i].found = found }
        if state == .done, let n = Int(found.split(separator: " ").first ?? "") { facts += n } else if state == .done { facts += 1 }
    }

    // MARK: gathering (off the main thread)

    nonisolated private static func gather(_ id: String) -> (String, String) {
        switch id {
        case "system": return system()
        case "apps": return apps()
        case "folders": return folders()
        case "recent": return recent()
        case "calendar": return calendars()
        case "people": return people()
        case "tools": return tools()
        case "shortcuts": return shortcuts()
        case "defaults": return defaults()
        default: return ("", "")
        }
    }

    nonisolated private static let home = NSHomeDirectory()
    /// Day-job folders stay out: work and personal are kept apart.
    nonisolated private static let workFolders = ["/Code/nectar", "/.claude-nectar"]
    nonisolated private static func excluded(_ path: String) -> Bool { workFolders.contains { path.contains(home + $0) || path.hasPrefix("~" + $0) } }

    nonisolated private static func shell(_ tool: String, _ args: [String], timeout: TimeInterval = 6) -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = out; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "" }
        // Drain the pipe while it runs: a big answer would otherwise fill it and stall the tool.
        nonisolated(unsafe) var data = Data()
        let reader = Thread { data = out.fileHandleForReading.readDataToEndOfFile() }
        reader.start()
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(50_000) }
        if p.isRunning { p.terminate() }
        while !reader.isFinished && Date() < deadline.addingTimeInterval(2) { usleep(20_000) }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func system() -> (String, String) {
        var lines: [String] = []
        let model = shell("/usr/sbin/sysctl", ["-n", "hw.model"])
        let chip = shell("/usr/sbin/sysctl", ["-n", "machdep.cpu.brand_string"])
        let v = ProcessInfo.processInfo.operatingSystemVersion
        lines.append("- \(chip.isEmpty ? "Mac" : chip) (\(model)), macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion), \(ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory)) memory")
        lines.append("- Computer name: \(Host.current().localizedName ?? "?"), user: \(NSUserName()) (\(NSFullUserName()))")
        if let values = try? URL(fileURLWithPath: home).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
           let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity {
            lines.append("- Disk: \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free of \(ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file))")
        }
        lines.append("- Time zone: \(TimeZone.current.identifier), language: \(Locale.preferredLanguages.prefix(2).joined(separator: ", ")), region: \(Locale.current.region?.identifier ?? "?")")
        let screens = NSScreen.screens.map { "\(Int($0.frame.width))×\(Int($0.frame.height))\($0.safeAreaInsets.top > 0 ? " (built-in, notch)" : "")" }
        lines.append("- Displays: \(screens.joined(separator: ", "))")
        return (lines.joined(separator: "\n"), chip.isEmpty ? "Ready" : chip.replacingOccurrences(of: "Apple ", with: ""))
    }

    nonisolated private static func apps() -> (String, String) {
        var names = Set<String>()
        for dir in ["/Applications", "/Applications/Utilities", "\(home)/Applications", "/System/Applications", "/System/Applications/Utilities"] {
            for item in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where item.hasSuffix(".app") {
                names.insert(String(item.dropLast(4)))
            }
        }
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        let dock = (UserDefaults(suiteName: "com.apple.dock")?.array(forKey: "persistent-apps") as? [[String: Any]])?
            .compactMap { (($0["tile-data"] as? [String: Any])?["file-label"] as? String) } ?? []
        var lines = ["- Installed (\(names.count)): " + names.sorted().joined(separator: ", ")]
        if !dock.isEmpty { lines.append("- In the Dock (favourites): " + dock.joined(separator: ", ")) }
        lines.append("- Open now: " + running.joined(separator: ", "))
        return (lines.joined(separator: "\n"), "\(names.count) apps")
    }

    nonisolated private static func folders() -> (String, String) {
        let fm = FileManager.default
        var lines: [String] = []
        for name in ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music"] {
            let n = (try? fm.contentsOfDirectory(atPath: "\(home)/\(name)").filter { !$0.hasPrefix(".") }.count) ?? -1
            if n >= 0 { lines.append("- ~/\(name): \(n) items") }
        }
        // Projects: folders with a .git, up to three levels under ~/Code, ~/Developer, ~/Projects, ~/src.
        var projects: [(String, Date)] = []
        func scan(_ path: String, depth: Int) {
            guard depth <= 3, projects.count < 120, !excluded(path) else { return }
            if fm.fileExists(atPath: "\(path)/.git") {
                let d = (try? fm.attributesOfItem(atPath: "\(path)/.git")[.modificationDate] as? Date) ?? .distantPast
                projects.append((path.replacingOccurrences(of: home, with: "~"), d))
                return
            }
            for child in (try? fm.contentsOfDirectory(atPath: path)) ?? [] where !child.hasPrefix(".") && child != "node_modules" {
                var dir: ObjCBool = false
                if fm.fileExists(atPath: "\(path)/\(child)", isDirectory: &dir), dir.boolValue { scan("\(path)/\(child)", depth: depth + 1) }
            }
        }
        for root in ["Code", "Developer", "Projects", "src", "dev"] where fm.fileExists(atPath: "\(home)/\(root)") { scan("\(home)/\(root)", depth: 0) }
        if !projects.isEmpty {
            let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
            lines.append("- Code projects (git), most recently touched first:")
            for p in projects.sorted(by: { $0.1 > $1.1 }).prefix(40) { lines.append("  - \(p.0) (\(fmt.string(from: p.1)))") }
        }
        let cloud = "\(home)/Library/Mobile Documents/com~apple~CloudDocs"
        if fm.fileExists(atPath: cloud) { lines.append("- iCloud Drive is on") }
        return (lines.joined(separator: "\n"), projects.isEmpty ? "\(lines.count) folders" : "\(projects.count) projects")
    }

    nonisolated private static func recent() -> (String, String) {
        // Spotlight: documents you changed in the last week (skips caches, build output and app data).
        let out = shell("/usr/bin/mdfind", ["-onlyin", home, "kMDItemFSContentChangeDate >= $time.today(-7) && kMDItemContentTypeTree == public.content"], timeout: 10)
        let skip = ["/Library/", "/.build/", "/node_modules/", "/DerivedData/", "/.git/", "/dist/", "/build/", "/.Trash/", "/Caches/", "/Pods/", "/vendor/"]
        let candidates = out.split(separator: "\n").map(String.init).filter { p in
            !excluded(p) && !skip.contains { p.contains($0) } && !p.split(separator: "/").contains { $0.hasPrefix(".") }
        }
        // Newest first.
        let files = candidates.prefix(4000).map { p in (p, (try? FileManager.default.attributesOfItem(atPath: p)[.modificationDate] as? Date) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }.map(\.0)
        guard !files.isEmpty else { return ("", "Nothing found") }
        let lines = files.prefix(40).map { "- " + $0.replacingOccurrences(of: home, with: "~") }
        return ("Changed this week:\n" + lines.joined(separator: "\n"), "\(min(files.count, 40)) files")
    }

    nonisolated private static func calendars() -> (String, String) {
        let store = EKEventStore()
        var lines: [String] = [], count = 0
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            let cals = store.calendars(for: .event)
            lines.append("- Calendars: " + cals.map(\.title).joined(separator: ", "))
            let now = Date(), end = now.addingTimeInterval(14 * 86_400)
            let events = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil)).sorted { $0.startDate < $1.startDate }
            let fmt = DateFormatter(); fmt.dateFormat = "EEE d MMM HH:mm"
            if !events.isEmpty {
                lines.append("- Next two weeks:")
                for e in events.prefix(25) { lines.append("  - \(fmt.string(from: e.startDate)) \(e.title ?? "Untitled")\(e.location.map { $0.isEmpty ? "" : " @ \($0)" } ?? "")") }
            }
            count += events.count
        }
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
            let lists = store.calendars(for: .reminder)
            lines.append("- Reminder lists: " + lists.map(\.title).joined(separator: ", "))
            let wait = DispatchSemaphore(value: 0); nonisolated(unsafe) var open: [EKReminder] = []
            store.fetchReminders(matching: store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)) { open = $0 ?? []; wait.signal() }
            _ = wait.wait(timeout: .now() + 4)
            if !open.isEmpty { lines.append("- Open reminders (\(open.count)): " + open.prefix(30).compactMap(\.title).joined(separator: "; ")) }
            count += open.count
        }
        return (lines.joined(separator: "\n"), lines.isEmpty ? "" : "\(count) items")
    }

    nonisolated private static func people() -> (String, String) {
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return ("", "") }
        let store = CNContactStore()
        var lines: [String] = []
        if let me = try? store.unifiedMeContactWithKeys(toFetch: [CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor, CNContactOrganizationNameKey as CNKeyDescriptor, CNContactJobTitleKey as CNKeyDescriptor]) {
            lines.append("- The owner: \(me.givenName) \(me.familyName)\(me.organizationName.isEmpty ? "" : ", \(me.jobTitle.isEmpty ? "" : me.jobTitle + " at ")\(me.organizationName)")")
        }
        var favourites: [String] = [], total = 0
        let request = CNContactFetchRequest(keysToFetch: [CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor])
        try? store.enumerateContacts(with: request) { c, _ in
            total += 1
            if favourites.count < 60 { favourites.append("\(c.givenName) \(c.familyName)".trimmingCharacters(in: .whitespaces)) }
        }
        lines.append("- \(total) contacts, e.g. " + favourites.filter { !$0.isEmpty }.prefix(60).joined(separator: ", "))
        return (lines.joined(separator: "\n"), "\(total) contacts")
    }

    nonisolated private static func tools() -> (String, String) {
        let path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:\(home)/.local/bin"
        let names = ["git", "node", "pnpm", "npm", "python3", "swift", "xcodebuild", "docker", "kubectl", "aws", "terraform", "go", "cargo", "gh", "brew", "claude", "ffmpeg"]
        let found = names.filter { n in path.split(separator: ":").contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(n)") } }
        var lines = ["- Command-line tools: " + found.joined(separator: ", ")]
        let brew = shell("/opt/homebrew/bin/brew", ["leaves"], timeout: 8)
        if !brew.isEmpty { lines.append("- Homebrew (installed on purpose): " + brew.split(separator: "\n").prefix(80).joined(separator: ", ")) }
        let xcodes = ((try? FileManager.default.contentsOfDirectory(atPath: "/Applications")) ?? []).filter { $0.hasPrefix("Xcode") }
        if !xcodes.isEmpty { lines.append("- Xcode: " + xcodes.joined(separator: ", ")) }
        return (lines.joined(separator: "\n"), "\(found.count) tools")
    }

    nonisolated private static func shortcuts() -> (String, String) {
        let list = shell("/usr/bin/shortcuts", ["list"], timeout: 8).split(separator: "\n").map(String.init)
        guard !list.isEmpty else { return ("", "None yet") }
        return ("- Your Shortcuts (run with the shortcut tool): " + list.prefix(100).joined(separator: ", "), "\(list.count) shortcuts")
    }

    nonisolated private static func defaults() -> (String, String) {
        var lines: [String] = []
        let ws = NSWorkspace.shared
        if let browser = ws.urlForApplication(toOpen: URL(string: "https://example.com")!) { lines.append("- Default browser: \(browser.deletingPathExtension().lastPathComponent)") }
        if let mail = ws.urlForApplication(toOpen: URL(string: "mailto:a@b.c")!) { lines.append("- Default mail app: \(mail.deletingPathExtension().lastPathComponent)") }
        lines.append("- Appearance: \(UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" ? "Dark" : "Light")")
        let wifi = shell("/usr/sbin/ipconfig", ["getifaddr", "en0"])
        lines.append("- Network: \(wifi.isEmpty ? "Wi-Fi off or not connected" : "on Wi-Fi")")
        return (lines.joined(separator: "\n"), "\(lines.count) settings")
    }
}
