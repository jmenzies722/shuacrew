import Testing
@testable import ShuaCrewCore

@Suite struct SpeechChunkerTests {
    func cut(_ s: String, first: Bool = true) -> String? { SpeechChunker.early(s, first: first).map { String(s[..<$0]) } }

    @Test func firstPhraseGoesAtAPause() {
        #expect(cut("Sure, I can") == nil) // too short yet
        #expect(cut("It's sunny in Toronto, about 4 degrees") == "It's sunny in Toronto, ")
        #expect(cut("That costs 3,000 dollars and") == nil) // a number, not a pause
    }

    @Test func longFirstPhraseWithoutPauseCutsAtASpace() {
        #expect(cut("I looked through your calendar and the next thing you have is lunch") == "I looked through your calendar and the next thing you have is ")
    }

    @Test func laterSentencesOnlyCutWhenLong() {
        #expect(cut("Then I opened Safari, and", first: false) == nil)
        #expect(cut("Then I opened Safari and searched for the newest release notes from Apple, and", first: false) != nil)
        #expect(cut("Run `swift build`, then") == nil)
    }
}
