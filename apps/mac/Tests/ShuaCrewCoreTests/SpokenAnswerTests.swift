import Testing
@testable import ShuaCrewCore

struct SpokenAnswerTests {
    @Test func yes() {
        for w in ["Yes.", "yeah go ahead", "Okay", "do it", "Sure, send it", "go for it"] { #expect(SpokenAnswer.yesOrNo(w) == true, "\(w)") }
    }
    @Test func no() {
        for w in ["No.", "don't", "Cancel that", "never mind", "wait", "nope"] { #expect(SpokenAnswer.yesOrNo(w) == false, "\(w)") }
    }
    @Test func neither() {
        for w in ["what's the weather", "yesterday's email", "nobody told me", "okra recipes"] { #expect(SpokenAnswer.yesOrNo(w) == nil, "\(w)") }
    }
}
