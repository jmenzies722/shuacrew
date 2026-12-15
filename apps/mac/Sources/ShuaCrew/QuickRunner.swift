import AppKit
import ShuaCrewCore

/// Runs a `QuickCommand` on the Mac, in well under a second, with no trip to Claude. Returns what happened in a few
/// words, or nil when it can't be done this way (no such app…), and the question then goes to Shua's brain as usual.
@MainActor
enum QuickRunner {
    /// Owner, 2026-12-15: "everything goes through the models". The only command still run on the Mac is guest mode,
    /// a privacy switch that shouldn't itself be sent to Claude. Music, volume, timers, reminders, undo and the rest go
    /// to the brain, which has a tool for each, and Whisper's careful reading is never skipped for an "instant" one.
    static func local(_ c: QuickCommand) -> Bool {
        if case .guest = c { return true }
        return false
    }

    /// Allowed from the lock screen too (the same as the brain's locked mode: music, volume, plus the time).
    static func allowedLocked(_ c: QuickCommand) -> Bool {
        switch c {
        case .media, .volume, .volumeStep, .mute, .time, .date, .timer, .cancelTimer: true
        case .open, .darkMode, .undo, .remind, .focus, .note, .guest, .day, .tips: false
        }
    }

    /// Whether the result is worth saying out loud (music and volume speak for themselves).
    static func speaks(_ c: QuickCommand) -> Bool {
        switch c {
        case .media, .volume, .volumeStep, .mute: false
        default: true
        }
    }

    /// Set by the notch: guest mode and the day sheet live there.
    static var onGuest: (Bool) -> String = { _ in "" }
    static var onDay: () -> String? = { nil }
    static var onTips: () -> String? = { nil }
    static var isPlaying: () -> Bool = { false }

    static func run(_ c: QuickCommand, timer: (Double, String?) -> String, remind: (String, Date) -> String = { _, _ in "" }) async -> String? {
        switch c {
        case .media(let command):
            let r = await Task.detached { SparkHands.media(["command": command]) }.value
            guard r.ok else { return nil }
            return ["pause": "Paused", "play": "Playing", "next": "Next song", "previous": "Previous song"][command] ?? r.message
        case .volume(let level):
            let before = UndoLog.currentVolume()
            let r = await Task.detached { SparkHands.volume(level: level, delta: 0) }.value
            if r.ok, let before { UndoLog.shared.record(.volume(previous: before), "changed the volume") }
            return r.ok ? r.message : nil
        case .volumeStep(let step):
            let before = UndoLog.currentVolume()
            let r = await Task.detached { SparkHands.volume(level: nil, delta: step) }.value
            if r.ok, let before { UndoLog.shared.record(.volume(previous: before), "changed the volume") }
            return r.ok ? r.message : nil
        case .mute:
            let r = await Task.detached { SparkHands.media(["command": "mute"]) }.value
            return r.ok ? r.message : nil
        case .timer(let seconds, let label):
            return timer(Double(seconds), label)
        case .cancelTimer:
            return timer(0, nil)
        case .darkMode(let on):
            var a: [String: Any] = ["what": "dark_mode"]
            if let on { a["on"] = on }
            let before = UndoLog.darkModeOn
            let r = SparkHands.system(a)
            if r.ok { UndoLog.shared.record(.darkMode(previous: before), "switched the appearance") }
            return r.ok ? r.message : nil
        case .remind(let seconds, let text):
            let at = Date().addingTimeInterval(Double(seconds))
            _ = remind(text, at)
            let mins = seconds / 60
            return "I'll remind you to \(text.prefix(1).lowercased() + text.dropFirst()) in \(mins >= 60 && mins % 60 == 0 ? "\(mins / 60) hour\(mins == 60 ? "" : "s")" : mins > 0 ? "\(mins) minute\(mins == 1 ? "" : "s")" : "\(seconds) seconds")."
        case .undo:
            return await UndoLog.shared.undo()
        case .focus(let minutes):
            return FocusSession.start(minutes: minutes, timer: timer, playing: isPlaying())
        case .note(let text):
            return await QuickNote.save(text)
        case .guest(let on):
            return onGuest(on)
        case .day:
            return onDay()
        case .tips:
            return onTips()
        case .time:
            return "It's " + Date().formatted(date: .omitted, time: .shortened) + "."
        case .date:
            return "It's " + Date().formatted(.dateTime.weekday(.wide).month(.wide).day()) + "."
        case .open(let name):
            guard let app = installedApp(named: name) else { return nil }
            let bundle = Bundle(url: app.url)?.bundleIdentifier
            let wasRunning = bundle.map { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? true
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: app.url, configuration: config)
            if !wasRunning, let bundle { UndoLog.shared.record(.openedApp(bundle: bundle, name: app.name), "opened \(app.name)") }
            return "Opening \(app.name)"
        }
    }

    /// An installed app whose name matches what was said ("notion", "vs code", "the music app").
    static func installedApp(named said: String) -> (name: String, url: URL)? {
        let apps = installed()
        guard let i = AppMatch.pick(said, running: apps.map { ($0.name, $0.url.path) }) else { return nil }
        // Only a close match: "open the" or "open ma" shouldn't launch something random.
        let q = said.lowercased().replacingOccurrences(of: "the ", with: "")
        let name = apps[i].name.lowercased()
        guard name == q || name.hasPrefix(q) || (AppMatch.aliases[q]?.lowercased() == name) || q.count >= 4 else { return nil }
        return apps[i]
    }

    private static var cache: (at: Date, apps: [(name: String, url: URL)])?

    private static func installed() -> [(name: String, url: URL)] {
        if let cache, Date().timeIntervalSince(cache.at) < 300 { return cache.apps }
        let fm = FileManager.default
        let roots = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        var apps: [(name: String, url: URL)] = []
        for root in roots {
            for item in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where item.hasSuffix(".app") {
                apps.append((String(item.dropLast(4)), URL(fileURLWithPath: root + "/" + item)))
            }
        }
        cache = (Date(), apps)
        return apps
    }
}
