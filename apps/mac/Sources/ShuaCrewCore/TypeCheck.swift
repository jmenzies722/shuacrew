/// Did typing land? Judged from what the focused field read before and after.
public enum TypeCheck: Equatable, Sendable {
    /// The field changed (or now holds the text).
    case landed
    /// Readable, unchanged and without the text: nothing arrived, so another way in is safe.
    case nothing
    /// Unchanged but already holding the text (typed over the same words?): can't tell, so don't type it again.
    case unchanged
    /// The field says nothing.
    case unreadable

    public static func judge(before: String?, after: String?, text: String) -> TypeCheck {
        guard let after else { return .unreadable }
        guard let before else { return after.contains(text) ? .landed : .unreadable }
        if after != before { return .landed }
        return after.contains(text) ? .unchanged : .nothing
    }
}
