import AppKit
import ApplicationServices
import ShuaCrewCore

/// "Watch me": while you show Shua how you do something, this notes which app you're in, the name of what you click
/// and the shortcuts you press. It never keeps what you type (only how much), skips password managers and private
/// windows, lives in memory only, and stops by itself after five minutes.
@MainActor
final class Teach {
    static let shared = Teach()
    private var log = TeachLog()
    private var monitor: Any?
    private var observer: NSObjectProtocol?
    private var timeout: DispatchWorkItem?
    /// Watching started or stopped (the notch shows a red dot while it's on).
    var onChange: (Bool) -> Void = { _ in }
    var watching: Bool { monitor != nil }
    var count: Int { log.steps.count }

    func perform(_ a: [String: Any]) -> [String: Any] {
        switch a["op"] as? String ?? "" {
        case "start":
            guard AXIsProcessTrusted() else { return ["ok": false, "message": "Shua needs Accessibility (System Settings → Privacy & Security) to see what you click."] }
            start()
            return ["ok": true, "message": "Watching. Tell them: go ahead and do it once, then say what to call it. A red dot in the notch shows you're watching; typing is never recorded."]
        case "stop":
            let steps = stop()
            return ["ok": true, "steps": steps, "message": "Saw \(steps.count) steps."]
        case "cancel":
            _ = stop()
            return ["ok": true, "message": "Stopped watching. Nothing was kept."]
        default:
            return ["ok": false, "message": "Unknown teach op."]
        }
    }

    func start() {
        _ = stop()
        log = TeachLog()
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != Bundle.main.bundleIdentifier, let name = front.localizedName { log.add(.app(name)) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let name = app?.localizedName ?? "", own = app?.bundleIdentifier == Bundle.main.bundleIdentifier
            Task { @MainActor in if !own { self?.log.add(.app(name)) } }
        }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] e in
            let type = e.type, flags = e.modifierFlags, code = e.keyCode, chars = e.charactersIgnoringModifiers ?? ""
            let at = NSEvent.mouseLocation
            Task { @MainActor in self?.saw(type: type, flags: flags, keyCode: code, chars: chars, at: at) }
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.watching else { return }
            _ = self.stop()
            Log.line("teach: stopped after five minutes, nothing kept")
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: work)
        onChange(true)
        Log.line("teach: watching")
    }

    @discardableResult func stop() -> [String] {
        guard watching else { return [] }
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        monitor = nil; observer = nil
        timeout?.cancel(); timeout = nil
        log.finish()
        onChange(false)
        Log.line("teach: stopped with \(log.steps.count) steps")
        return log.steps
    }

    /// For rehearsals: the same path a real click or key takes, without one.
    func rehearse(_ e: TeachLog.Event) { log.add(e) }

    private func saw(type: NSEvent.EventType, flags: NSEvent.ModifierFlags, keyCode: UInt16, chars: String, at point: NSPoint) {
        guard watching, !log.full else { return }
        if type == .keyDown {
            let special: [UInt16: String] = [36: "Return", 48: "Tab", 53: "Esc", 51: "Delete", 76: "Enter"]
            if flags.contains(.command) || flags.contains(.control) {
                log.add(.shortcut(TeachLog.keys(control: flags.contains(.control), option: flags.contains(.option), shift: flags.contains(.shift), command: flags.contains(.command), key: special[keyCode] ?? chars)))
            } else if let name = special[keyCode], name != "Delete" {
                log.add(.shortcut(name))
            } else {
                log.add(.typed(1)) // how much, never what
            }
            return
        }
        // A click: the name of the thing under the pointer, from Accessibility. Never its contents.
        guard let screen = NSScreen.screens.first else { return }
        var el: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(screen.frame.height - point.y), &el) == .success, let el else { log.add(.click(label: "", role: "")); return }
        func text(_ attr: String, of e: AXUIElement) -> String { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? (v as? String ?? "") : "" }
        // A private window (private browsing, sign-in, bank, work): the click is not recorded at all.
        var window: CFTypeRef?
        let title = AXUIElementCopyAttributeValue(el, kAXWindowAttribute as CFString, &window) == .success ? text(kAXTitleAttribute, of: window as! AXUIElement) : ""
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        guard Rewind.allowed(app: app, window: title) else { return }
        let role = text(kAXRoleAttribute, of: el)
        var label = text(kAXTitleAttribute, of: el)
        if label.isEmpty { label = text(kAXDescriptionAttribute, of: el) }
        if label.isEmpty, role == "AXStaticText" || role == "AXLink" || role == "AXMenuItem" { label = String(text(kAXValueAttribute, of: el).prefix(40)) }
        log.add(.click(label: label, role: TeachLog.role(role)))
    }
}
