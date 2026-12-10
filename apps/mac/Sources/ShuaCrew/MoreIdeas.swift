import AppKit
import CoreAudio
import CoreLocation
import EventKit
import ShuaCrewCore
import SwiftUI

/// Guest mode: someone else is at the Mac. Nothing is remembered, nothing is kept, the screen isn't sent.
enum Guest { nonisolated(unsafe) static var on = false }

/// Small things the notch shows by itself: battery and headphones, rain before you leave, something copied on your
/// iPhone, a call in progress, and the week on Sunday. Each is a setting, and none of them speaks or opens the notch.
@MainActor
final class Glances {
    static let shared = Glances()
    private weak var notch: NotchController?
    private var slow: Timer?, fast: Timer?
    private var lastBattery: Int?, wasCharging: Bool?
    private var lastOutput: String?
    private var meeting = MeetingMode(), meetingTitle = ""
    private var rainedFor = ""
    private var lastSong = ""
    static let weekFile = NSHomeDirectory() + "/.shuacrew/week.json"

    static func on(_ key: String) -> Bool { UserDefaults.standard.object(forKey: "shua." + key) as? Bool ?? true }

    func start(_ notch: NotchController) {
        self.notch = notch
        lastOutput = AudioOutputs.current()?.name
        if let b = Battery.read() { lastBattery = b.percent; wasCharging = b.charging }
        let s = Timer(timeInterval: 60, repeats: true) { [weak self] _ in Task { @MainActor in self?.minute() } }
        let f = Timer(timeInterval: 6, repeats: true) { [weak self] _ in Task { @MainActor in self?.moment() } }
        s.tolerance = 10; f.tolerance = 1
        RunLoop.main.add(s, forMode: .common); RunLoop.main.add(f, forMode: .common)
        slow = s; fast = f
    }

    /// Show a row in the notch for a while. Tapping it asks Shua `ask`, if there is one.
    func glance(_ a: LiveActivity, seconds: Double) {
        guard let notch, !notch.model.locked else { return }
        notch.showActivity(a)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak notch] in notch?.endActivity(a.id) }
    }

    private func minute() {
        guard let notch, !notch.model.locked else { return }
        battery()
        weather()
        saveWeek()
        weekWrap()
    }

    private func moment() {
        guard let notch, !notch.model.locked else { return }
        headphones()
        call()
        // A video playing in the browser has no notification to wait for: look, but only while nothing else plays.
        if Self.on("browserPlaying"), notch.model.playing?.playing != true || SparkHands.browsers.contains(notch.model.playing?.app ?? ""), SparkHands.browserRunning() { notch.refreshMusic() }
    }

    // MARK: battery and headphones

    private func battery() {
        guard Self.on("glances"), let b = Battery.read() else { return }
        defer { lastBattery = b.percent; wasCharging = b.charging }
        if b.charging, wasCharging == false {
            glance(LiveActivity(id: "battery", symbol: "battery.100.bolt", title: "Charging", detail: "\(b.percent)% now", short: "\(b.percent)%", progress: Double(b.percent) / 100, tint: .green), seconds: 6)
        } else if let t = Glance.batteryAlert(percent: b.percent, charging: b.charging, last: lastBattery) {
            glance(LiveActivity(id: "battery", symbol: t <= 10 ? "battery.0" : "battery.25", title: "Battery at \(b.percent)%", detail: "Plug in soon", short: "\(b.percent)%",
                                progress: Double(b.percent) / 100, tint: t <= 10 ? .red : .orange), seconds: 10)
        }
    }

    private func headphones() {
        guard Self.on("glances"), let out = AudioOutputs.current() else { return }
        defer { lastOutput = out.name }
        guard let last = lastOutput, last != out.name, out.transport == kAudioDeviceTransportTypeBluetooth || out.transport == kAudioDeviceTransportTypeBluetoothLE else { return }
        let name = out.name, symbol = out.symbol
        Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            p.arguments = ["SPBluetoothDataType", "-json"]
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
            try? p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let levels = Glance.pods(json: data, named: name)
            await MainActor.run {
                Glances.shared.glance(LiveActivity(id: "headphones", symbol: symbol, title: name, detail: levels ?? "Connected",
                                                   short: levels?.split(separator: " ").first(where: { $0.hasSuffix("%") }).map(String.init) ?? "", tint: .teal), seconds: 7)
            }
        }
    }

    // MARK: meeting mode

    private func call() {
        guard Self.on("meetingMode"), let notch else { return }
        let appOpen = NSWorkspace.shared.runningApplications.contains { LookToTalk.callApps.contains($0.bundleIdentifier ?? "") }
        let inCall = appOpen && LookToTalk.micInUseElsewhere(ourselves: notch.micOurs)
        switch meeting.tick(inCall: inCall, now: Date()) {
        case .started:
            meetingTitle = DayPlan.current() ?? "On a call"
            Log.line("meeting mode: started")
        case .ended(let minutes):
            notch.endActivity("meeting")
            Log.line("meeting mode: ended after \(minutes) min")
            if minutes >= 1 { DayLog.shared.count(meeting: true) }
            if minutes >= 3 {
                glance(LiveActivity(id: "meeting-notes", symbol: "note.text", title: "Notes for \(meetingTitle)?", detail: "\(minutes) min · tap and Shua starts them", short: "Notes", tint: .yellow,
                                    ask: "My call \"\(meetingTitle)\" just ended after \(minutes) minutes. Make a note in Notes titled with its name and today's date, with the attendees from my calendar if you can find them and empty Decisions and Action items sections, then open it."), seconds: 45)
            }
        case nil: break
        }
        if let since = meeting.since {
            let mins = Int(Date().timeIntervalSince(since) / 60)
            notch.showActivity(LiveActivity(id: "meeting", symbol: "video.fill", title: meetingTitle, detail: "Started \(since.formatted(date: .omitted, time: .shortened))", short: "\(mins)m", tint: .green))
        }
    }

    // MARK: rain before you leave

    private func weather() {
        guard Self.on("weatherEdge"), let next = NextEvent.read() else { return }
        let mins = next.when.timeIntervalSinceNow / 60, key = "\(next.title)|\(next.when.timeIntervalSince1970)"
        guard mins >= 10, mins <= 60, key != rainedFor else { return }
        let status = CLLocationManager().authorizationStatus
        guard status == .authorizedAlways || status == .authorized else { return } // never asks by itself
        rainedFor = key
        Task { @MainActor in
            guard let here = await Location.shared.current(),
                  let url = URL(string: String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.2f&longitude=%.2f&hourly=precipitation_probability&forecast_days=2&timezone=auto", here.coordinate.latitude, here.coordinate.longitude)),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let hourly = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["hourly"] as? [String: Any],
                  let times = hourly["time"] as? [String], let raw = hourly["precipitation_probability"] as? [Any],
                  let chance = Glance.rain(times: times, chances: raw.map { ($0 as? NSNumber)?.intValue ?? 0 }, at: next.when),
                  let line = Glance.rainLine(chance: chance, event: next.title) else { return }
            Log.line("weather glance: \(chance)% before the next event")
            self.glance(LiveActivity(id: "rain", symbol: "cloud.rain.fill", title: "Take an umbrella", detail: line, short: "\(chance)%", tint: .blue), seconds: 20)
        }
    }

    // MARK: from your iPhone

    func handoff(_ text: String) {
        guard Self.on("handoff"), !Guest.on else { return }
        let one = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        Log.line("handoff: something copied on another device")
        glance(LiveActivity(id: "handoff", symbol: "iphone", title: "From your iPhone", detail: String(one.prefix(60)), short: "Ask", tint: .indigo, ask: Glance.handoffAsk(text)), seconds: 20)
    }

    // MARK: the week

    func week() -> [WeekWrap.Day] {
        guard let d = FileManager.default.contents(atPath: Self.weekFile) else { return [] }
        return (try? JSONDecoder().decode([WeekWrap.Day].self, from: d)) ?? []
    }

    private func update(_ change: (inout WeekWrap.Day) -> Void) {
        guard !Guest.on else { return }
        var days = week()
        let today = DayReview.day(Date())
        if days.last?.date != today { days.append(.init(date: today)) }
        change(&days[days.count - 1])
        if days.count > 7 { days.removeFirst(days.count - 7) }
        guard let d = try? JSONEncoder().encode(days) else { return }
        FileManager.default.createFile(atPath: Self.weekFile, contents: d, attributes: [.posixPermissions: 0o600])
    }

    private func saveWeek() {
        guard Self.on("weekWrap") else { return }
        let asks = ChatHistory.shared.items.filter { Calendar.current.isDateInToday($0.date) && !$0.asked.isEmpty }.count
        update { $0.seconds = DayLog.shared.tally.seconds; $0.asks = asks }
    }

    func song(_ title: String, _ artist: String) {
        let s = "\(title) — \(artist)"
        guard Self.on("weekWrap"), !title.isEmpty, s != lastSong else { return }
        lastSong = s
        update { if $0.songs.count < 80 { $0.songs.append(s) } }
    }

    func weekCard(_ days: [WeekWrap.Day], streak: Int) -> AnswerCard? {
        let rows = WeekWrap.rows(days, streak: streak)
        guard !rows.isEmpty else { return nil }
        return AnswerCard(["kind": "brief", "title": "Your week", "subtitle": "The last \(days.count) day\(days.count == 1 ? "" : "s") on this Mac",
                           "items": rows.map { ["title": $0.title, "detail": $0.detail, "symbol": $0.symbol] }])
    }

    private func weekWrap() {
        let now = Date(), today = DayReview.day(now), c = Calendar.current.dateComponents([.weekday, .hour], from: now)
        guard Self.on("weekWrap"), !Guest.on, WeekWrap.due(weekday: c.weekday ?? 0, hour: c.hour ?? 0, shown: UserDefaults.standard.string(forKey: "shua.weekWrapShown") ?? "", today: today),
              let card = weekCard(week(), streak: Prefs.shared.trophies ? TrophyCase.shared.streak : 0), notch?.showSheet(card) == true else { return }
        UserDefaults.standard.set(today, forKey: "shua.weekWrapShown")
        Log.line("weekly wrap shown")
    }
}

/// The rest of today from your calendars, as a sheet under the notch.
@MainActor
enum DayPlan {
    private static let store = EKEventStore()
    private static var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    static func events(from: Date, to: Date) -> [EKEvent] {
        guard allowed else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil)).filter { !$0.isAllDay && $0.status != .canceled }.sorted { $0.startDate < $1.startDate }
    }

    /// The event happening right now, if any.
    static func current() -> String? {
        let now = Date()
        return events(from: now.addingTimeInterval(-4 * 3600), to: now.addingTimeInterval(600)).last { $0.startDate <= now.addingTimeInterval(600) && $0.endDate > now }?.title
    }

    static func card(now: Date = Date()) -> AnswerCard? {
        let end = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400)
        let time: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }
        var items: [[String: Any]] = events(from: now.addingTimeInterval(-3600), to: end).filter { $0.endDate > now }.prefix(6).map { e in
            let place = (e.location ?? "").split(separator: "\n").first.map(String.init) ?? ""
            return ["title": e.title ?? "Busy", "detail": "\(time(e.startDate)) – \(time(e.endDate))\(place.isEmpty ? "" : " · \(place)")", "symbol": e.startDate <= now ? "record.circle" : "calendar"]
        }
        if !allowed { items = [["title": "Calendar is off", "detail": "Allow Calendars in Settings → Permissions", "symbol": "calendar.badge.exclamationmark"]] }
        else if items.isEmpty { items = [["title": "Nothing else today", "detail": "The rest of the day is yours", "symbol": "checkmark.circle.fill"]] }
        return AnswerCard(["kind": "brief", "title": "Rest of today", "subtitle": now.formatted(.dateTime.weekday(.wide).month(.wide).day()), "items": items])
    }
}

/// A quick note: your words go straight into Notes, with the app and window you were in when you said them.
@MainActor
enum QuickNote {
    static func save(_ text: String) async -> String? {
        let front = NSWorkspace.shared.frontmostApplication.flatMap { $0.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : $0.localizedName } ?? ""
        let win = AXIsProcessTrusted() ? Desk.windows().first.flatMap { $0.win.app == front ? $0.win.title : nil } ?? "" : ""
        // A private window's title doesn't follow you into a note.
        let window = Rewind.privateApps.contains(front) || win.lowercased().contains("private") || win.lowercased().contains("password") ? "" : win
        let html = QuickNoteText.html(text, app: front, window: window, when: Date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
        if let dry = ProcessInfo.processInfo.environment["SHUACREW_NOTE_DRY"] { try? html.write(toFile: dry, atomically: true, encoding: .utf8); return "Noted (dry run)." }
        let body = html.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let ok = await Task.detached { () -> Bool in
            var error: NSDictionary?
            _ = NSAppleScript(source: "with timeout of 5 seconds\ntell application \"Notes\" to make new note with properties {body:\"\(body)\"}\nend timeout")?.executeAndReturnError(&error)
            return error == nil
        }.value
        Log.line("quick note: \(ok ? "saved" : "Notes didn't take it")")
        if ok { DayLog.shared.count(meeting: false) }
        return ok ? "Noted." : nil
    }
}

/// A focus session: the timer, music for deep work if nothing is playing, and your own "Shua Focus" shortcut if you
/// have one (that's how a Focus gets switched on: macOS only lets Shortcuts do it).
@MainActor
enum FocusSession {
    static func start(minutes: Int, timer: (Double, String?) -> String, playing: Bool) -> String {
        _ = timer(Double(minutes * 60), "Focus")
        if Glances.on("focusMusic"), !playing { Task { _ = await Soundtrack.shared.perform(["op": "start", "kind": "deep"]) } }
        Task.detached {
            let list = Process(); list.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts"); list.arguments = ["list"]
            let pipe = Pipe(); list.standardOutput = pipe; list.standardError = Pipe()
            guard (try? list.run()) != nil else { return }
            let names = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            guard names.split(separator: "\n").contains("Shua Focus") else { return }
            let run = Process(); run.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts"); run.arguments = ["run", "Shua Focus"]
            try? run.run()
        }
        return "Focus for \(minutes) minutes."
    }
}

extension SparkHands {
    nonisolated static let browsers: Set<String> = ["Google Chrome", "Safari"]
    nonisolated static func browserRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").isEmpty || !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty
    }

    private nonisolated static func tabScript(_ app: String, _ js: String) -> String {
        let run = app == "Safari" ? "do JavaScript \"\(js)\" in t" : "execute t javascript \"\(js)\""
        return """
        tell application "\(app)"
          repeat with w in windows
            repeat with t in tabs of w
              if URL of t contains "youtube.com/watch" then return (\(run))
            end repeat
          end repeat
          return ""
        end tell
        """
    }

    /// A YouTube video in Chrome or Safari, in the same shape as `nowPlaying` (needs "Allow JavaScript from Apple
    /// Events" in that browser; without it nothing is shown).
    nonisolated static func browserPlaying() -> [String: Any]? {
        let js = "(function(){var v=document.querySelector('video');if(!v||!v.duration)return '';return [v.paused?0:1,Math.floor(v.currentTime),Math.floor(v.duration),document.title.replace(/ - YouTube$/,'')].join('|')})()"
        for (app, bundle) in [("Google Chrome", "com.google.Chrome"), ("Safari", "com.apple.Safari")] where !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty {
            var error: NSDictionary?
            guard let out = NSAppleScript(source: "with timeout of 2 seconds\n\(tabScript(app, js))\nend timeout")?.executeAndReturnError(&error).stringValue, !out.isEmpty else { continue }
            let p = out.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard p.count == 4, let position = Double(p[1]), let duration = Double(p[2]) else { continue }
            return ["title": p[3], "artist": "YouTube", "app": app, "playing": p[0] == "1", "position": position, "duration": duration, "art": ""]
        }
        return nil
    }

    nonisolated static func browserCommand(_ app: String, _ command: String, seconds: Double? = nil) {
        let js: String
        switch command {
        case "toggle": js = "var v=document.querySelector('video');if(v){v.paused?v.play():v.pause()}"
        case "play": js = "var v=document.querySelector('video');if(v)v.play()"
        case "pause": js = "var v=document.querySelector('video');if(v)v.pause()"
        case "next": js = "var b=document.querySelector('.ytp-next-button');if(b)b.click()"
        case "previous": js = "var v=document.querySelector('video');if(v)v.currentTime=0"
        case "seek": js = "var v=document.querySelector('video');if(v)v.currentTime=\(Int(seconds ?? 0))"
        default: return
        }
        var error: NSDictionary?
        _ = NSAppleScript(source: "with timeout of 2 seconds\n\(tabScript(app, js))\nend timeout")?.executeAndReturnError(&error)
    }
}
