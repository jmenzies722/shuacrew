import Foundation

/// Shua's answers arrive as Markdown, a few characters at a time. The notch draws inline Markdown only (bold, code,
/// links), so this turns the block parts into plain lines it can show (bullets, headings, fences) and, while the
/// answer is still streaming, hides half-arrived syntax so `**bo` or `[the post](https://sw` never flashes on screen.
public enum AnswerText {
    public static func prepare(_ raw: String, streaming: Bool) -> String {
        var out: [String] = []
        var fenced = false
        var blanks = 0
        for sub in raw.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(sub)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { fenced.toggle(); continue }
            if fenced {
                // Code keeps its spacing and reads as code.
                if !trimmed.isEmpty, !line.contains("`") { line = "`" + line + "`" }
            } else if trimmed.isEmpty {
                blanks += 1
                if blanks > 1 || out.isEmpty { continue }
                line = ""
            } else if trimmed.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }), trimmed.count >= 3 {
                continue // a rule: the gap around it is enough
            } else if let h = heading(trimmed) {
                line = "**" + h.replacingOccurrences(of: "**", with: "") + "**"
            } else if let (indent, rest) = bullet(line) {
                line = indent + "•  " + rest
            } else if trimmed.hasPrefix(">") {
                line = "│ " + trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
            }
            if !trimmed.isEmpty { blanks = 0 }
            out.append(line)
        }
        while out.last == "" { out.removeLast() }
        var text = out.joined(separator: "\n")
        if streaming { text = settle(text) }
        return text
    }

    private static func heading(_ s: String) -> String? {
        let hashes = s.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), s.dropFirst(hashes).first == " " else { return nil }
        return s.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
    }

    private static func bullet(_ line: String) -> (String, String)? {
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let body = line.dropFirst(indent.count)
        guard let mark = body.first, "-*+".contains(mark), body.dropFirst().first == " " else { return nil }
        return (indent, body.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }

    /// Mid-stream: a link that hasn't finished shows only its name, and bold or code that hasn't closed is closed.
    private static func settle(_ text: String) -> String {
        var text = text
        if let open = text.lastIndex(of: "["), !text[open...].contains("\n") {
            let tail = text[open...]
            let complete = tail.contains("](") && tail.last == ")" || tail.range(of: #"^\[[^\]]*\]\([^)]*\)"#, options: .regularExpression) != nil
            if !complete, tail.range(of: #"^\[[^\]]*(\](\([^)]*)?)?$"#, options: .regularExpression) != nil {
                let name = tail.dropFirst().prefix { $0 != "]" }
                text = String(text[..<open]) + name
            }
        }
        let lastLine = text.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        if lastLine.components(separatedBy: "`").count % 2 == 0 { text += "`" }
        else if lastLine.components(separatedBy: "**").count % 2 == 0 {
            if lastLine.hasSuffix("**") { text.removeLast(2) } else { text += "**" }
        }
        return text
    }
}
