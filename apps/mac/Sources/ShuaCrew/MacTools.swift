import AppKit
import CoreGraphics
import Foundation

/// Mac tricks Shua runs by intent ("I want to wipe my screen", "keep my Mac awake for the talk", "how's my battery"):
/// the brain's `system` tool names one and the action server lands here. Each says plainly what it did.
@MainActor
enum MacTools {
    static func run(_ what: String, _ a: [String: Any]) -> (ok: Bool, message: String)? {
        let on = a["on"] as? Bool
        let level = a["level"] as? Int
        switch what {
        case "clean_screen":
            return CleanScreen.shared.start(seconds: level.map { max(10, min(180, $0)) } ?? 60)
        case "keep_awake":
            return KeepAwake.set(on == false ? 0 : (level ?? 60) * 60)
        case "desktop_icons":
            return finder("CreateDesktop", on ?? true, done: (on ?? true) ? "Desktop icons are back" : "Desktop icons hidden")
        case "hidden_files":
            return finder("AppleShowAllFiles", on ?? true, done: (on ?? true) ? "Finder shows hidden files now" : "Hidden files are hidden again")
        case "presentation_mode":
            let start = on ?? true
            let icons = finder("CreateDesktop", !start, done: "")
            let awake = KeepAwake.set(start ? 3 * 3600 : 0)
            return (icons.ok && awake.ok, start ? "Presentation mode on: desktop icons hidden and the Mac stays awake for 3 hours" : "Presentation mode off: icons back, normal sleep")
        case "eject_all":
            let ok = AppleScript.run("tell application \"Finder\" to eject (every disk whose ejectable is true)")
            return ok ? (true, "Ejected every removable disk") : (false, "Couldn't eject. A disk may be in use: close what's using it and ask again.")
        case "mac_stats":
            return (true, stats())
        default:
            return nil
        }
    }

    /// A Finder preference, then a Finder relaunch so it takes effect.
    private static func finder(_ key: String, _ value: Bool, done: String) -> (ok: Bool, message: String) {
        guard shell("/usr/bin/defaults", ["write", "com.apple.finder", key, "-bool", value ? "true" : "false"]) != nil else { return (false, "Couldn't change Finder's setting.") }
        _ = shell("/usr/bin/killall", ["Finder"])
        return (true, done)
    }

    /// Battery, storage, memory and the busiest apps, in one short paragraph the brain can read out.
    private static func stats() -> String {
        var lines: [String] = []
        if let batt = shell("/usr/bin/pmset", ["-g", "batt"]) {
            let pct = batt.firstMatch(of: #/(\d+)%/#).map { String($0.1) } ?? "?"
            let state = batt.contains("AC Power") ? "plugged in" : "on battery"
            let left = batt.firstMatch(of: #/(\d+:\d+) remaining/#).map { ", \($0.1) left" } ?? ""
            lines.append("Battery \(pct)% (\(state)\(left))")
        }
        if let io = shell("/usr/sbin/ioreg", ["-r", "-c", "AppleSmartBattery"]) {
            let cycles = io.firstMatch(of: #/"CycleCount" ?= ?(\d+)/#).map { String($0.1) }
            let maxCap = io.firstMatch(of: #/"NominalChargeCapacity" ?= ?(\d+)/#).flatMap { Double($0.1) }
            let design = io.firstMatch(of: #/"DesignCapacity" ?= ?(\d+)/#).flatMap { Double($0.1) }
            var health = ""
            if let m = maxCap, let d = design, d > 0 { health = ", health \(Int((m / d * 100).rounded()))%" }
            if let c = cycles { lines.append("Battery cycles \(c)\(health)") }
        }
        if let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
           let free = values.volumeAvailableCapacityForImportantUsage, let total = values.volumeTotalCapacity {
            let f = ByteCountFormatter.string(fromByteCount: free, countStyle: .file), t = ByteCountFormatter.string(fromByteCount: Int64(total), countStyle: .file)
            lines.append("Storage: \(f) free of \(t)")
        }
        if let pressure = shell("/usr/bin/memory_pressure", ["-Q"]), let pct = pressure.firstMatch(of: #/free percentage: (\d+)%/#) {
            lines.append("Memory \(100 - (Int(pct.1) ?? 0))% in use")
        }
        if let top = shell("/bin/ps", ["-Aceo", "pcpu,comm", "-r"]) {
            let busiest = top.split(separator: "\n").dropFirst().prefix(3).map { $0.trimmingCharacters(in: .whitespaces) }
                .map { line -> String in let parts = line.split(separator: " ", maxSplits: 1); return parts.count == 2 ? "\(parts[1]) \(parts[0])%" : line }
            if !busiest.isEmpty { lines.append("Busiest: " + busiest.joined(separator: ", ")) }
        }
        return lines.joined(separator: ". ") + "."
    }

    @discardableResult static func shell(_ path: String, _ args: [String]) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}

private enum AppleScript {
    static func run(_ source: String) -> Bool {
        var error: NSDictionary?
        NSAppleScript(source: "with timeout of 20 seconds\n\(source)\nend timeout")?.executeAndReturnError(&error)
        return error == nil
    }
}

/// `caffeinate` for a while: the display and the Mac stay awake, and it ends on its own.
@MainActor
enum KeepAwake {
    private static var process: Process?

    static func set(_ seconds: Int) -> (ok: Bool, message: String) {
        process?.terminate(); process = nil
        guard seconds > 0 else { return (true, "Normal sleep is back") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        p.arguments = ["-di", "-t", "\(seconds)"]
        guard (try? p.run()) != nil else { return (false, "Couldn't keep the Mac awake.") }
        process = p
        let minutes = seconds / 60
        return (true, minutes >= 60 && minutes % 60 == 0 ? "Staying awake for \(minutes / 60) hour\(minutes == 60 ? "" : "s")" : "Staying awake for \(minutes) minutes")
    }

    static func stop() { process?.terminate(); process = nil }
}

/// Cleaning mode: every screen goes black and the keyboard and trackpad stop doing anything, so you can wipe them.
/// It ends by itself (60 s by default, 3 min at most), or when you hold Esc for two seconds. If macOS won't let Shua
/// hold the keyboard (Accessibility off), nothing is locked and it says so, so it can never trap you.
@MainActor
final class CleanScreen {
    static let shared = CleanScreen()

    private var windows: [NSWindow] = []
    private var labels: [NSTextField] = []
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var ends = Date()
    private var ticker: Timer?
    fileprivate var escDown: Date?
    var active: Bool { tap != nil }

    func start(seconds: Int) -> (ok: Bool, message: String) {
        if active { ends = Date().addingTimeInterval(TimeInterval(seconds)); return (true, "Cleaning mode extended to \(seconds) seconds") }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        var mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        mask |= CGEventMask(1) << 14 // system-defined: brightness, volume and media keys
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: cleanTapCallback, userInfo: nil) else {
            return (false, "Cleaning mode needs ShuaCrew in Privacy & Security → Accessibility, so I didn't lock anything.")
        }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        ends = Date().addingTimeInterval(TimeInterval(seconds))
        for screen in NSScreen.screens { cover(screen) }
        NSCursor.hide()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in Task { @MainActor in CleanScreen.shared.tick() } }
        Log.line("clean screen on for \(seconds) s")
        return (true, "Cleaning mode on for \(seconds) seconds: screen black, keyboard and trackpad locked. Hold Esc for 2 seconds to finish early.")
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        self.tap = nil; source = nil; escDown = nil
        ticker?.invalidate(); ticker = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []; labels = []
        NSCursor.unhide()
        Log.line("clean screen off")
    }

    fileprivate func tick() {
        let left = max(0, Int(ends.timeIntervalSinceNow.rounded(.up)))
        if left == 0 { stop(); return }
        if let down = escDown, Date().timeIntervalSince(down) >= 2 { stop(); return }
        let text = "Cleaning mode · ends in \(left) s · hold Esc to finish"
        labels.forEach { $0.stringValue = text }
        if let tap, !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    fileprivate func reenable() { if let tap { CGEvent.tapEnable(tap: tap, enable: true) } }

    private func cover(_ screen: NSScreen) {
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        w.level = .screenSaver
        w.backgroundColor = .black
        w.isOpaque = true
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.setFrame(screen.frame, display: true)
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = NSColor(white: 1, alpha: 0.28)
        label.alignment = .center
        label.frame = NSRect(x: 0, y: 40, width: screen.frame.width, height: 20)
        w.contentView?.addSubview(label)
        w.orderFrontRegardless()
        windows.append(w); labels.append(label)
    }
}

/// Swallows every event while cleaning; notes when Esc goes down and up for the hold-to-finish.
private func cleanTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated { CleanScreen.shared.reenable() }
        return nil
    }
    if type == .keyDown || type == .keyUp, event.getIntegerValueField(.keyboardEventKeycode) == 53 { // Esc
        let repeatDown = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        MainActor.assumeIsolated {
            if type == .keyUp { CleanScreen.shared.escDown = nil } else if !repeatDown || CleanScreen.shared.escDown == nil {
                if CleanScreen.shared.escDown == nil { CleanScreen.shared.escDown = Date() }
            }
        }
    }
    return nil
}
