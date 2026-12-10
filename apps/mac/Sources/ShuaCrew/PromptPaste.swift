import AppKit
import ApplicationServices

/// Speak to prompt: the prompt Shua wrote from what you said goes into the field you're typing in. It is pasted,
/// never sent (no Return), checked afterwards where the app lets us read the field, and "undo that" takes it out.
@MainActor
enum PromptPaste {
    /// `SHUACREW_PASTE_DRY=<file>`: write what would be pasted to a file instead (for checks that mustn't type).
    private static var dry: String? { ProcessInfo.processInfo.environment["SHUACREW_PASTE_DRY"] }

    static func paste(_ text: String) async -> [String: Any] {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return ["ok": false, "message": "There was no prompt to paste."] }
        if let dry {
            try? prompt.write(toFile: dry, atomically: true, encoding: .utf8)
            return ["ok": true, "message": "Dry run: the prompt was written to a file, not pasted."]
        }
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier else {
            copy(prompt)
            return ["ok": false, "message": "No other app is in front, so nothing was pasted. The prompt is on the clipboard: tell them to press ⌘V where they want it."]
        }
        let name = app.localizedName ?? "the app"
        let field = focusedElement(of: app)
        let before = field.flatMap(value)
        Dictation.insert(prompt, exactly: true)
        if let bundle = app.bundleIdentifier { UndoLog.shared.record(.typed(bundle: bundle, name: name), "pasted a prompt in \(name)") }
        try? await Task.sleep(for: .milliseconds(450))
        // Did it land? Only some apps let us read the field back; say which case this is instead of assuming.
        let probe = String(prompt.prefix(24))
        if let field, let after = value(field) {
            if after.contains(probe) { return ["ok": true, "verified": true, "message": "Pasted into \(name) and checked: it's in the field. Return was not pressed. \"Undo that\" removes it."] }
            if after == (before ?? "") {
                // Nothing changed: keep it within reach rather than pretend.
                try? await Task.sleep(for: .milliseconds(500)) // after Dictation has put the old clipboard back
                copy(prompt)
                return ["ok": false, "verified": false, "message": "I pasted into \(name) but the field didn't change, so it probably didn't land. The prompt is on the clipboard: tell them to click the field and press ⌘V."]
            }
        }
        return ["ok": true, "verified": false, "message": "Pasted into \(name) without pressing Return. This app doesn't let me read the field back, so I couldn't confirm it landed; say that. \"Undo that\" removes it."]
    }

    private static func copy(_ text: String) {
        ClipHistory.shared.skip()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func focusedElement(of app: NSRunningApplication) -> AXUIElement? {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &ref) == .success, let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }

    private static func value(_ element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &ref) == .success else { return nil }
        return ref as? String
    }
}
