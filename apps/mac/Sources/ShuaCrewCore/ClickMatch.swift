import Foundation

/// Does what's under the pointer match what Shua meant to click? Used to stop a click that would land on the
/// wrong thing, without blocking clicks where the screen simply doesn't say what's there.
public enum ClickMatch {
    public enum Verdict: Equatable { case agrees, unknown, differs }

    static let filler: Set<String> = ["the", "a", "an", "button", "link", "icon", "tab", "menu", "field", "box", "item", "to", "of", "in", "on", "for"]

    public static func words(_ text: String) -> Set<String> {
        let parts = text.lowercased().unicodeScalars.split { !CharacterSet.alphanumerics.contains($0) }.map { String(String.UnicodeScalarView($0)) }
        return Set(parts.filter { $0.count >= 2 && !filler.contains($0) })
    }

    /// `expected` is what Shua says it's clicking; `found` is what the screen says is at that point.
    public static func compare(expected: String, found: String) -> Verdict {
        let e = words(expected), f = words(found)
        if e.isEmpty || f.isEmpty { return .unknown }
        if !e.isDisjoint(with: f) { return .agrees }
        // "Sign in" vs "Signin", "Settings…" vs "Setting": compare with the gaps closed.
        let a = e.sorted().joined(), b = f.sorted().joined()
        if a.count >= 4, b.count >= 4, a.contains(b) || b.contains(a) || a.hasPrefix(b.prefix(5)) || b.hasPrefix(a.prefix(5)) { return .agrees }
        return .differs
    }

    /// What changed between two readings of the screen's state, in words; nil when nothing did.
    public static func change(before: [String: String], after: [String: String]) -> String? {
        for key in ["app", "window", "windows", "focus", "target", "sheet"] where before[key] != after[key] {
            switch key {
            case "app": return "\(after[key] ?? "another app") came to the front"
            case "window": return "the window is now “\(after[key] ?? "")”"
            case "windows": return "a window opened or closed"
            case "focus": return "focus moved to \(after[key].flatMap { $0.isEmpty ? nil : $0 } ?? "something else")"
            case "sheet": return "a menu or dialog \(after[key] == "1" ? "opened" : "closed")"
            default: return "what's under the pointer changed"
            }
        }
        return nil
    }
}
