import AppKit
import ApplicationServices
import ShuaCrewCore

/// Tidy my desk: arranges the real windows (through Accessibility; nothing is clicked or typed, no app is brought
/// forward), remembers named layouts in ~/.shuacrew/desk-layouts.json (0600), and can always put things back.
@MainActor
enum Desk {
    struct Live { let element: AXUIElement; var win: DeskLayout.Win }
    static let file = NSHomeDirectory() + "/.shuacrew/desk-layouts.json"
    /// SHUACREW_DESK_DRY=1: work everything out from the real windows and say it, but move nothing.
    static var dry: Bool { ProcessInfo.processInfo.environment["SHUACREW_DESK_DRY"] != nil }
    /// The windows as they were before the last arrangement (the elements themselves, so titles may change).
    private static var before: [(element: AXUIElement, frame: DeskLayout.Rect)] = []

    // MARK: reading

    private static func value<T>(_ e: AXUIElement, _ attr: String) -> T? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? v as? T : nil
    }
    private static func frame(of e: AXUIElement) -> DeskLayout.Rect? {
        var p: CFTypeRef?, s: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &p) == .success,
              AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &s) == .success, let p, let s else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return .init(x: point.x, y: point.y, w: size.width, h: size.height)
    }

    /// The main screen's usable area (under the menu bar, clear of the Dock), top-left origin.
    static var stage: DeskLayout.Rect {
        guard let s = NSScreen.main, let primary = NSScreen.screens.first else { return .init(x: 0, y: 25, w: 1440, h: 850) }
        let v = s.visibleFrame
        return .init(x: v.minX, y: primary.frame.height - v.maxY, w: v.width, h: v.height)
    }

    /// Apps with a full-screen window, seen on the last look: they have their own Space and can't be arranged.
    private(set) static var fullScreen: [String] = []
    private static var fullNote: String { fullScreen.isEmpty ? "" : " In full screen (can't be arranged until it leaves full screen): \(fullScreen.joined(separator: ", "))." }

    /// Ordinary, visible windows on the main screen, front app first. `own`: only this app's (for the rehearsal).
    static func windows(own: Bool = false) -> [Live] {
        let me = ProcessInfo.processInfo.processIdentifier
        // Front-to-back order of apps, from the window server's list.
        var order: [pid_t] = []
        for info in (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? [] {
            guard (info[kCGWindowLayer as String] as? Int) == 0, let pid = info[kCGWindowOwnerPID as String] as? pid_t, !order.contains(pid) else { continue }
            order.append(pid)
        }
        let stage = self.stage
        var out: [Live] = []
        fullScreen = []
        for pid in order where own ? pid == me : pid != me {
            guard let app = NSRunningApplication(processIdentifier: pid), own || app.activationPolicy == .regular, !app.isHidden else { continue }
            let ax = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(ax, 0.4) // a hung app must never hang Shua
            let list: [AXUIElement] = value(ax, kAXWindowsAttribute) ?? []
            for w in list {
                if let min: Bool = value(w, kAXMinimizedAttribute), min { continue }
                if let full: Bool = value(w, "AXFullScreen"), full { if !fullScreen.contains(app.localizedName ?? "") { fullScreen.append(app.localizedName ?? "An app") }; continue }
                let sub: String = value(w, kAXSubroleAttribute) ?? ""
                guard sub == (kAXStandardWindowSubrole as String) || own, let f = frame(of: w), f.w > 120, f.h > 80 else { continue }
                // On the main screen: its middle is there.
                let mid = (x: f.x + f.w / 2, y: f.y + f.h / 2)
                guard mid.x >= stage.x - 1, mid.x <= stage.x + stage.w + 1, mid.y >= 0, mid.y <= stage.y + stage.h + 1 else { continue }
                out.append(Live(element: w, win: .init(app: app.localizedName ?? "App", title: value(w, kAXTitleAttribute) ?? "", frame: f)))
            }
        }
        return out
    }

    // MARK: moving

    @discardableResult private static func set(_ e: AXUIElement, _ r: DeskLayout.Rect) -> Bool {
        var p = CGPoint(x: r.x, y: r.y), s = CGSize(width: r.w, height: r.h)
        guard let pv = AXValueCreate(.cgPoint, &p), let sv = AXValueCreate(.cgSize, &s) else { return false }
        // Size, place, size again: a window at the screen's edge refuses to grow until it has moved.
        AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, sv)
        let ok = AXUIElementSetAttributeValue(e, kAXPositionAttribute as CFString, pv) == .success
        AXUIElementSetAttributeValue(e, kAXSizeAttribute as CFString, sv)
        return ok
    }

    /// Moves the windows, then reads each one back: only what really landed counts.
    private static func apply(_ moves: [(live: Live, to: DeskLayout.Rect)], what: String) -> (ok: Bool, message: String) {
        guard !moves.isEmpty else { return (false, "There are no windows to arrange on this screen." + fullNote) }
        let names = moves.map { $0.live.win.app }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ")
        if dry { return (true, "Dry run: would arrange \(moves.count) window\(moves.count == 1 ? "" : "s") (\(names)): " + moves.map { "\($0.live.win.app) → \(Int($0.to.x)),\(Int($0.to.y)) \(Int($0.to.w))×\(Int($0.to.h))" }.joined(separator: "; ")) }
        before = moves.map { ($0.live.element, $0.live.win.frame) }
        var landed = 0, placed = 0
        for m in moves {
            set(m.live.element, m.to)
            guard let now = frame(of: m.live.element) else { continue }
            if now.near(m.to) { landed += 1 } else if abs(now.x - m.to.x) <= 14 && abs(now.y - m.to.y) <= 14 { placed += 1 } // moved, but the app keeps its own size
        }
        UndoLog.shared.record(.desk, what)
        if landed + placed == 0 { return (false, "I tried to arrange the windows, but none of them moved. Say it didn't work.") }
        let short = moves.count - landed - placed
        return (true, "\(what): \(landed + placed) window\(landed + placed == 1 ? "" : "s") (\(names))" + (placed > 0 ? "; \(placed) kept \(placed == 1 ? "its" : "their") own size" : "") + (short > 0 ? "; \(short) wouldn't move" : "") + ". Say \"put it back\" to undo.")
    }

    /// Everything back where it was before the last arrangement. True when every window still open went back.
    static func putBack() -> (ok: Bool, message: String) {
        guard !before.isEmpty else { return (false, "I haven't arranged anything to put back.") }
        var back = 0
        for b in before { set(b.element, b.frame); if frame(of: b.element)?.near(b.frame) == true { back += 1 } }
        let total = before.count
        before = []
        return back == 0 ? (false, "I tried to put the windows back, but they didn't move.") : (true, "Put \(back) of \(total) window\(total == 1 ? "" : "s") back where \(total == 1 ? "it was" : "they were").")
    }

    /// The front window of the app you were in goes to the left or right half of the screen (ShuaCrew has the other).
    static func beside(left: Bool) -> (ok: Bool, message: String) {
        guard AXIsProcessTrusted() else { return (false, "Shua needs Accessibility to move the other app") }
        guard let front = windows().first else { return (false, "no other window to put beside it") }
        let s = stage, half = (s.w / 2).rounded()
        let r = apply([(live: front, to: .init(x: left ? s.x : s.x + half, y: s.y, w: half, h: s.h))], what: "Side by side with ShuaCrew")
        return (r.ok, r.ok ? front.win.app : "\(front.win.app) didn't move")
    }

    // MARK: saved layouts

    static func layouts() -> [String: [DeskLayout.Win]] {
        guard let d = FileManager.default.contents(atPath: file) else { return [:] }
        return (try? JSONDecoder().decode([String: [DeskLayout.Win]].self, from: d)) ?? [:]
    }
    private static func write(_ all: [String: [DeskLayout.Win]]) {
        guard let d = try? JSONEncoder().encode(all) else { return }
        FileManager.default.createFile(atPath: file, contents: d, attributes: [.posixPermissions: 0o600])
    }
    private static func key(_ name: String, in all: [String: [DeskLayout.Win]]) -> String? { all.keys.first { $0.lowercased() == name.lowercased() } }

    // MARK: the tool

    static func perform(_ a: [String: Any]) -> (ok: Bool, message: String) {
        guard AXIsProcessTrusted() else { return (false, "Shua needs Accessibility (System Settings → Privacy & Security) to move windows.") }
        let op = a["op"] as? String ?? "tidy", name = (a["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        switch op {
        case "list":
            let wins = windows(), saved = layouts().keys.sorted()
            return (true, "Open here: " + (wins.isEmpty ? "no windows" : wins.map { "\($0.win.app)\($0.win.title.isEmpty ? "" : " (\($0.win.title.prefix(40)))")" }.joined(separator: "; "))
                + ". Saved layouts: " + (saved.isEmpty ? "none" : saved.joined(separator: ", ")) + "." + fullNote)
        case "tidy", "focus", "split", "grid":
            let wins = windows()
            let style = DeskLayout.Style(rawValue: op) ?? DeskLayout.style(for: wins.count)
            let frames = DeskLayout.arrange(style, count: wins.count, in: stage)
            return apply(Array(zip(wins, frames)).map { (live: $0.0, to: $0.1) }, what: style == .focus ? "Centred the front window" : style == .split ? "Side by side" : "Tiled")
        case "save":
            guard !name.isEmpty else { return (false, "Give the layout a name.") }
            let wins = windows().map(\.win)
            guard !wins.isEmpty else { return (false, "There are no windows to save.") }
            var all = layouts(); if let old = key(name, in: all) { all[old] = nil }
            all[name] = wins; write(all)
            return (true, "Saved “\(name)”: \(wins.count) window\(wins.count == 1 ? "" : "s"). Say “\(name) layout” to get it back; a Focus with the same name applies it by itself.")
        case "restore":
            let all = layouts()
            guard let k = key(name, in: all), let saved = all[k] else { return (false, "There's no layout called “\(name)”. Saved: \(all.keys.sorted().joined(separator: ", ")).") }
            let wins = windows()
            let moves = DeskLayout.match(saved: saved, now: wins.map(\.win)).map { (live: wins[$0.index], to: $0.frame) }
            guard !moves.isEmpty else { return (false, "None of the apps in “\(k)” are open right now.") }
            return apply(moves, what: "“\(k)” layout")
        case "delete":
            var all = layouts()
            guard let k = key(name, in: all) else { return (false, "There's no layout called “\(name)”.") }
            all[k] = nil; write(all)
            return (true, "Deleted the “\(k)” layout.")
        case "put_back":
            return putBack()
        default:
            return (false, "Unknown desk op \(op).")
        }
    }

    // MARK: pick up where you left off

    struct Left: Codable { var at: Date; var wins: [DeskLayout.Win] }
    static let leftFile = NSHomeDirectory() + "/.shuacrew/desk-last.json"

    /// The Mac is locking: remember where every window is, so coming back can put the desk as you left it.
    static func rememberNow() -> Int {
        guard AXIsProcessTrusted() else { return 0 }
        let wins = windows().map(\.win)
        guard !wins.isEmpty, let d = try? JSONEncoder().encode(Left(at: Date(), wins: wins)) else { return 0 }
        FileManager.default.createFile(atPath: leftFile, contents: d, attributes: [.posixPermissions: 0o600])
        return wins.count
    }

    /// You tapped "Pick up": the window you were in comes to the front, and the windows that drifted since go back
    /// to where they were. Nil when that app isn't open any more (the caller asks Shua instead). `rehearsal`: work
    /// it out and report, but raise and move nothing.
    static func resume(app: String, window: String, rehearsal: Bool = false) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let wins = windows()
        guard let target = wins.first(where: { $0.win.app == app && $0.win.title == window }) ?? wins.first(where: { $0.win.app == app }) else { return nil }
        var moves: [(live: Live, to: DeskLayout.Rect)] = []
        if let d = FileManager.default.contents(atPath: leftFile), let left = try? JSONDecoder().decode(Left.self, from: d), Date().timeIntervalSince(left.at) < 16 * 3600 {
            moves = DeskLayout.match(saved: left.wins, now: wins.map(\.win)).map { (live: wins[$0.index], to: $0.frame) }.filter { !$0.live.win.frame.near($0.to, within: 6) }
        }
        let what = target.win.title.isEmpty ? app : "\(app) — \(target.win.title.prefix(50))"
        if rehearsal || dry { return "would bring \(what) forward and move \(moves.count) drifted window\(moves.count == 1 ? "" : "s") back" }
        if !moves.isEmpty { _ = apply(moves, what: "Windows back where you left them") }
        AXUIElementPerformAction(target.element, kAXRaiseAction as CFString)
        var pid: pid_t = 0
        AXUIElementGetPid(target.element, &pid)
        NSRunningApplication(processIdentifier: pid)?.activate()
        return "Back in \(what)." + (moves.isEmpty ? "" : " \(moves.count) window\(moves.count == 1 ? "" : "s") back where you left \(moves.count == 1 ? "it" : "them").")
    }

    /// A Focus came on: if a layout carries its name, the desk follows (the way the Dock profile does).
    static func focusChanged(to name: String?) {
        guard let name, AXIsProcessTrusted(), key(name, in: layouts()) != nil else { return }
        let r = perform(["op": "restore", "name": name])
        Log.line("desk: \(name) Focus → \(r.message.prefix(120))")
    }

    /// Snapshot runs only: really moves this app's own window (never yours) into the focus spot and back, and reads
    /// the frame after each move; plus what a tidy of your real windows would do, without doing it.
    static func rehearse() -> String {
        guard AXIsProcessTrusted() else { return "desk rehearsal: no Accessibility permission for this copy, so window moves are unverified" }
        let all = windows()
        let plan = DeskLayout.arrange(DeskLayout.style(for: all.count), count: all.count, in: stage)
        var line = "desk rehearsal: sees \(all.count) of your windows (\(all.map { $0.win.app }.prefix(6).joined(separator: ", "))), would use \(DeskLayout.style(for: all.count).rawValue) → \(plan.count) frames (nothing of yours moved)"
        guard let mine = windows(own: true).first else { return line + "; own window not found, real move unverified" }
        let target = DeskLayout.arrange(.focus, count: 1, in: stage)[0]
        let small = DeskLayout.Rect(x: target.x + 40, y: target.y + 40, w: min(mine.win.frame.w, 1000), h: min(mine.win.frame.h, 700))
        set(mine.element, small)
        let moved = frame(of: mine.element).map { abs($0.x - small.x) <= 14 && abs($0.y - small.y) <= 14 } ?? false
        before = [(mine.element, mine.win.frame)]
        let back = putBack()
        line += "; own window really moved \(moved), put back \(back.ok)"
        // Pick up where you left off: remember the desk for real (reads only), then what a resume would do.
        let kept = rememberNow()
        if let front = all.first { line += "; remembered \(kept) windows; resume: \(resume(app: front.win.app, window: front.win.title, rehearsal: true) ?? "app not open")" }
        return line
    }
}
