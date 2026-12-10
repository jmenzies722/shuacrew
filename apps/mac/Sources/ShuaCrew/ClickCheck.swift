import AppKit
import ApplicationServices
import ShuaCrewCore

/// Accuracy for Shua's hands: what is really under the pointer before a click, and whether anything changed after.
/// Reads the screen through Accessibility only (no extra screenshots), so it costs a few milliseconds.
@MainActor
enum ClickCheck {
    struct Target {
        var name: String
        var role: String
        /// Global, top-left origin (the same space clicks use).
        var frame: CGRect?
        /// A real control (button, link, menu item, checkbox…), as opposed to a pane or a page.
        var control: Bool
    }

    private static func string(_ e: AXUIElement, _ attr: String) -> String {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attr as CFString, &ref) == .success else { return "" }
        if let s = ref as? String { return s }
        if let n = ref as? NSNumber { return n.stringValue }
        return ""
    }

    private static func frame(_ e: AXUIElement) -> CGRect? {
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &size) == .success,
              let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pos as! AXValue, .cgPoint, &p)
        AXValueGetValue(size as! AXValue, .cgSize, &s)
        return s.width > 0 && s.height > 0 ? CGRect(origin: p, size: s) : nil
    }

    static func frame(of element: AXUIElement) -> CGRect? { frame(element) }

    /// What the screen says is at `p`. Nil when it's one of Shua's own windows or the app won't say.
    static func target(at p: CGPoint) -> Target? {
        guard AXIsProcessTrusted() else { return nil }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success, let e = hit else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(e, &pid)
        if pid == ProcessInfo.processInfo.processIdentifier { return nil }
        let role = string(e, kAXRoleAttribute)
        let name = [string(e, kAXTitleAttribute), string(e, kAXDescriptionAttribute), role == "AXStaticText" || role == "AXLink" ? String(string(e, kAXValueAttribute).prefix(60)) : ""]
            .first { !$0.isEmpty } ?? ""
        let controls: Set<String> = ["AXButton", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXTab", "AXMenuButton", "AXDisclosureTriangle"]
        var f = frame(e)
        // A whole pane isn't a target worth outlining.
        if let r = f, r.width > 700 || r.height > 420 { f = nil }
        return Target(name: name, role: role, frame: f, control: controls.contains(role))
    }

    /// The readable state of the screen around `p`: enough to tell whether a click did something.
    static func state(at p: CGPoint) -> [String: String] {
        var s: [String: String] = [:]
        let front = NSWorkspace.shared.frontmostApplication
        s["app"] = front?.localizedName ?? ""
        if let front {
            let app = AXUIElementCreateApplication(front.processIdentifier)
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &ref) == .success, let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() {
                let w = ref as! AXUIElement
                s["window"] = string(w, kAXTitleAttribute)
                var kids: CFTypeRef?
                if AXUIElementCopyAttributeValue(w, kAXChildrenAttribute as CFString, &kids) == .success, let list = kids as? [AXUIElement] {
                    s["sheet"] = list.contains { ["AXSheet", "AXMenu", "AXPopover"].contains(string($0, kAXRoleAttribute)) } ? "1" : "0"
                }
            }
            var wins: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &wins) == .success, let list = wins as? [AXUIElement] { s["windows"] = String(list.count) }
            var focus: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focus) == .success, let focus, CFGetTypeID(focus) == AXUIElementGetTypeID() {
                let f = focus as! AXUIElement
                s["focus"] = [string(f, kAXRoleDescriptionAttribute), string(f, kAXTitleAttribute)].filter { !$0.isEmpty }.joined(separator: " ")
            }
        }
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success, let e = hit {
            s["target"] = [string(e, kAXRoleAttribute), string(e, kAXTitleAttribute), String(string(e, kAXValueAttribute).prefix(40)), string(e, "AXSelected"), string(e, "AXExpanded")].joined(separator: "|")
        }
        return s
    }

    /// Waits (up to ~0.7 s) for the screen to show the click took, and says what changed.
    static func confirm(at p: CGPoint, before: [String: String]) async -> String? {
        for _ in 0..<7 {
            try? await Task.sleep(for: .milliseconds(100))
            if let what = ClickMatch.change(before: before, after: state(at: p)) { return what }
        }
        return nil
    }
}
