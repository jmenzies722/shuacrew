import Foundation

/// Reading a spoken reply to "can I go ahead?".
public enum SpokenAnswer {
    /// "Yes", "go ahead", "do it" → true; "no", "cancel", "don't" → false; anything else (a new question) → nil.
    public static func yesOrNo(_ words: String) -> Bool? {
        let w = words.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if w.range(of: #"^(no|nope|nah|don'?t|do not|cancel|stop|never ?mind|not now|wait)\b"#, options: .regularExpression) != nil { return false }
        if w.range(of: #"^(yes|yeah|yep|yup|sure|ok|okay|go ahead|go for it|do it|allow|approve|sounds good|please do)\b"#, options: .regularExpression) != nil { return true }
        return nil
    }
}
