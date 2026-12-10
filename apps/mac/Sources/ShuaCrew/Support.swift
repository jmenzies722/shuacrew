import AppKit

/// One log for the notch app: ~/.shuacrew/notch.log (the brain's own lines go to brain.log next to it).
enum Log {
    static let dir = URL(fileURLWithPath: NSHomeDirectory() + "/.shuacrew")
    static let url = dir.appendingPathComponent("notch.log")
    static func line(_ text: String) {
        let entry = ISO8601DateFormatter().string(from: Date()) + " " + (text.hasSuffix("\n") ? text : text + "\n")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(entry.data(using: .utf8)!); try? h.close() }
        else { try? entry.write(to: url, atomically: true, encoding: .utf8) }
    }
}

enum MacActions {
    /// Give an app the front, for real: activate it, and (with Accessibility) mark it frontmost and raise its window.
    /// Retries for a moment, because a freshly opened app may not be running yet.
    static func bringToFront(_ bundleID: String?, tries: Int = 8) {
        guard let bundleID, let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
            if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { bringToFront(bundleID, tries: tries - 1) } }
            return
        }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return }
        app.activate(from: .current, options: [.activateAllWindows])
        if AXIsProcessTrusted() {
            let el = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetAttributeValue(el, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            var w: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXMainWindowAttribute as CFString, &w) == .success || AXUIElementCopyAttributeValue(el, kAXFocusedWindowAttribute as CFString, &w) == .success, let w {
                AXUIElementPerformAction(w as! AXUIElement, kAXRaiseAction as CFString)
            }
        }
        if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { bringToFront(bundleID, tries: tries - 1) } }
    }
}
