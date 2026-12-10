import Foundation

/// Where to cut streamed text so speech can start before a sentence is finished.
public enum SpeechChunker {
    /// The first phrase of a reply goes as soon as there's a natural pause (a comma, colon, semicolon or dash) after
    /// three words, or after nine words without one (cut at a space). Later on, only very long sentences are cut, at a
    /// pause after twelve words, so the voice keeps whole-sentence rhythm. Returns where to cut, or nil to keep waiting.
    public static func early(_ text: String, first: Bool) -> String.Index? {
        let minWords = first ? 3 : 12
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count > minWords else { return nil }
        // Inside a code block or a list marker, wait.
        if text.contains("`") || text.hasPrefix("-") || text.hasPrefix("*") { return nil }
        var count = 0, inWord = false
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if c.isWhitespace { inWord = false } else if !inWord { inWord = true; count += 1 }
            if count >= minWords, ",;:—–".contains(c) {
                let next = text.index(after: i)
                // Only once what follows has started (so "3,000" isn't cut).
                if next < text.endIndex, text[next].isWhitespace { return text.index(after: next) }
            }
            i = text.index(after: i)
        }
        guard first, words.count > 9, let space = text.lastIndex(where: \.isWhitespace) else { return nil }
        return text.index(after: space)
    }
}
