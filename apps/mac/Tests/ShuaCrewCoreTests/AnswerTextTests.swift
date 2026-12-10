import Testing
@testable import ShuaCrewCore

@Suite struct AnswerTextTests {
    @Test func bulletsHeadingsAndFencesBecomePlainLines() {
        let raw = "## What changed\n\n- one\n* two\n  - nested\n\n\n\n```swift\nlet a = 1\n```\n---\n> quoted"
        #expect(AnswerText.prepare(raw, streaming: false) == "**What changed**\n\n•  one\n•  two\n  •  nested\n\n`let a = 1`\n│ quoted")
    }

    @Test func boldIsNotABullet() {
        #expect(AnswerText.prepare("**Bold** start", streaming: false) == "**Bold** start")
    }

    @Test func halfArrivedSyntaxNeverShows() {
        #expect(AnswerText.prepare("Read [the post](https://sw", streaming: true) == "Read the post")
        #expect(AnswerText.prepare("Read [the po", streaming: true) == "Read the po")
        #expect(AnswerText.prepare("It is **appro", streaming: true) == "It is **appro**")
        #expect(AnswerText.prepare("Use `Inline", streaming: true) == "Use `Inline`")
        #expect(AnswerText.prepare("Done **", streaming: true) == "Done ")
    }

    @Test func finishedSyntaxIsLeftAlone() {
        let done = "Read [the post](https://swift.org/x) and **this** and `that`"
        #expect(AnswerText.prepare(done, streaming: true) == done)
        #expect(AnswerText.prepare("An array [1, 2] here", streaming: true) == "An array [1, 2] here")
        #expect(AnswerText.prepare("Read [the post](https://sw", streaming: false) == "Read [the post](https://sw")
    }
}
