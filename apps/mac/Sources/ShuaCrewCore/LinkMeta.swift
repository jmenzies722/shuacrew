import Foundation

/// Finding a web page's own picture (the one it offers for link previews), and deciding which addresses the app may
/// fetch at all: public https pages only, never this Mac or the local network.
public enum LinkMeta {
    /// The preview image a page declares in its head (Open Graph first, then Twitter cards), resolved against the page.
    public static func imageURL(inHTML html: String, base: URL) -> URL? {
        guard let tag = try? NSRegularExpression(pattern: #"<meta\b[^>]*>"#, options: [.caseInsensitive]),
              let attr = try? NSRegularExpression(pattern: #"([a-zA-Z:_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#) else { return nil }
        let ns = html as NSString
        var found: [String: String] = [:]
        for m in tag.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let t = ns.substring(with: m.range) as NSString
            var attrs: [String: String] = [:]
            for a in attr.matches(in: t as String, range: NSRange(location: 0, length: t.length)) {
                let value = a.range(at: 2).location != NSNotFound ? t.substring(with: a.range(at: 2)) : t.substring(with: a.range(at: 3))
                attrs[t.substring(with: a.range(at: 1)).lowercased()] = value
            }
            guard let key = (attrs["property"] ?? attrs["name"])?.lowercased(), let content = attrs["content"], !content.isEmpty else { continue }
            if found[key] == nil { found[key] = content }
        }
        for key in ["og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src"] {
            guard let raw = found[key] else { continue }
            let clean = decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: clean, relativeTo: base)?.absoluteURL, isPublicWeb(url) { return url }
        }
        return nil
    }

    /// Turns HTML character references back into characters: `&amp;`, `&#x2f;`, `&#58;` (some sites encode every
    /// punctuation mark in their addresses this way).
    public static func decodeEntities(_ text: String) -> String {
        guard text.contains("&"), let re = try? NSRegularExpression(pattern: #"&(#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|amp|quot|apos|lt|gt);"#) else { return text }
        let ns = text as NSString
        var out = ""
        var at = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at))
            let name = ns.substring(with: m.range(at: 1))
            var scalar: Unicode.Scalar?
            if name.hasPrefix("#x") || name.hasPrefix("#X") { scalar = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init) }
            else if name.hasPrefix("#") { scalar = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init) }
            else { scalar = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">"][name] }
            out += scalar.map { String(Character($0)) } ?? ns.substring(with: m.range)
            at = m.range.location + m.range.length
        }
        return out + ns.substring(from: at)
    }

    /// https, a real host name, and not this Mac or a private network.
    public static func isPublicWeb(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), !host.isEmpty, url.user == nil else { return false }
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") || host.hasSuffix(".internal") || host.hasSuffix(".lan") || !host.contains(".") { return false }
        if host.contains(":") || host.hasPrefix("[") { return false } // IPv6 literals
        let parts = host.split(separator: ".")
        if parts.count == 4, parts.allSatisfy({ UInt8($0) != nil }) { return false } // any bare IPv4 address
        return true
    }
}
