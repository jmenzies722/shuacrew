import Testing
@testable import ShuaCrewCore

@Suite struct MoodTests {
    @Test func aFlashWinsThenTheLongThinkThenTheHour() {
        #expect(Mood.pick(hour: 2, thinkingSeconds: 30, listening: false, flash: .happy) == .happy)
        #expect(Mood.pick(hour: 2, thinkingSeconds: 30, listening: false, flash: nil) == .focused)
        #expect(Mood.pick(hour: 14, thinkingSeconds: 3, listening: false, flash: nil) == .calm)
        #expect(Mood.pick(hour: 2, thinkingSeconds: nil, listening: false, flash: nil) == .sleepy)
        #expect(Mood.pick(hour: 23, thinkingSeconds: nil, listening: false, flash: nil) == .sleepy)
        #expect(Mood.pick(hour: 6, thinkingSeconds: nil, listening: false, flash: nil) == .calm)
        #expect(Mood.pick(hour: 2, thinkingSeconds: nil, listening: true, flash: nil) == .calm) // wide awake when you talk
    }

    @Test func everyMoodReadsDifferently() {
        let looks = Mood.allCases.map(\.eyes)
        for (i, a) in looks.enumerated() { for b in looks[(i + 1)...] { #expect(a != b) } }
        #expect(Mood.proud.eyes.smile.right && !Mood.proud.eyes.smile.left)
        #expect(Mood.sleepy.eyes.blinkFor > Mood.calm.eyes.blinkFor)
    }
}
