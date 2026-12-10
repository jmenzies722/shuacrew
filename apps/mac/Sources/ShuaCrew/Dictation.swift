import AppKit

/// Putting dictated words where you're typing: pasted (fast, exact, any app), then your clipboard is put back.
@MainActor
enum Dictation {
    static func insert(_ text: String, exactly: Bool = false) {
        let words = exactly ? text : text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        let board = NSPasteboard.general
        let saved: [NSPasteboardItem] = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        ClipHistory.shared.skip()
        board.clearContents()
        board.setString(words, forType: .string)
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down) // V
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
        Log.line("\(exactly ? "paste" : "dictation"): typed \(words.count) chars")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            board.clearContents()
            if !saved.isEmpty { board.writeObjects(saved) }
        }
    }
}
