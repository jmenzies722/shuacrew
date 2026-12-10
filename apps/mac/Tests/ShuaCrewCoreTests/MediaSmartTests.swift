import Testing
@testable import ShuaCrewCore

@Suite struct MediaSmartTests {
    @Test func longAudioSkipsBySeconds() {
        #expect(MediaSmart.skip(duration: 215) == .tracks)
        #expect(MediaSmart.skip(duration: 3600) == .seconds(back: 15, forward: 30))
        #expect(MediaSmart.jump(from: 10, by: -15, duration: 3600) == 0)
        #expect(MediaSmart.jump(from: 3590, by: 30, duration: 3600) == 3599)
        #expect(MediaSmart.jump(from: 100, by: 30, duration: 3600) == 130)
    }
    @Test func repeatCyclesAndModesParse() {
        #expect(MediaSmart.nextRepeat("off") == "all"); #expect(MediaSmart.nextRepeat("all") == "one"); #expect(MediaSmart.nextRepeat("one") == "off")
        #expect(MediaSmart.repeatSymbol("one") == "repeat.1")
        #expect(MediaSmart.modes("true, all") == (true, "all")); #expect(MediaSmart.modes("false,off") == (false, "off"))
        #expect(MediaSmart.modes("true,true") == (true, "all")); #expect(MediaSmart.modes("") == (false, "off"))
    }
    @Test func sleepTimer() {
        #expect(MediaSmart.sleepSeconds(.minutes(15), remaining: nil) == 900)
        #expect(MediaSmart.sleepSeconds(.endOfSong, remaining: 63) == 63.4)
        #expect(MediaSmart.sleepSeconds(.endOfSong, remaining: nil) == nil); #expect(MediaSmart.sleepSeconds(.endOfSong, remaining: 0) == nil)
        #expect(MediaSmart.left(900) == "15 min"); #expect(MediaSmart.left(42.2) == "43 s"); #expect(MediaSmart.left(-3) == "0 s")
    }
}
