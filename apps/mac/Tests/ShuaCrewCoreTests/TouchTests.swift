import Testing
@testable import ShuaCrewCore

@Suite struct TouchTests {
    @Test func stopEndsARunningTurn() {
        #expect(Steer.kind("Stop.", running: true) == .stop)
        #expect(Steer.kind("never mind", running: true) == .stop)
        #expect(Steer.kind("stop", running: false) == .ask)
    }
    @Test func anythingElseSteersWhileRunning() {
        #expect(Steer.kind("use the blue one instead", running: true) == .steer)
        #expect(Steer.kind("stop after the third file", running: true) == .steer)
        #expect(Steer.kind("use the blue one instead", running: false) == .ask)
    }
    @Test func scrubSnapsToSteps() {
        #expect(TimerScrub.step(left: 60) == 10)
        #expect(TimerScrub.step(left: 600) == 30)
        #expect(TimerScrub.step(left: 1800) == 60)
        #expect(TimerScrub.left(start: 600, points: 0) == 600)
        #expect(TimerScrub.left(start: 600, points: 56) == 720)   // four steps of 30 s
        #expect(TimerScrub.left(start: 613, points: -14) == 570)  // snapped, then one step back
    }
    @Test func scrubStaysInRange() {
        #expect(TimerScrub.left(start: 30, points: -1000) == 10)
        #expect(TimerScrub.left(start: 11 * 3600, points: 100_000) == 12 * 3600)
    }
    @Test func tilesParseAndSave() {
        #expect(ShelfTile.parse(nil) == ShelfTile.standard)
        #expect(ShelfTile.parse("") == [])
        #expect(ShelfTile.parse("focus,bogus,focus,next") == [.focus, .next])
        #expect(ShelfTile.parse("next,weather,focus,today,streak,timer").count == ShelfTile.most)
        #expect(ShelfTile.parse(ShelfTile.save([.streak, .timer])) == [.streak, .timer])
    }
    @Test func tilesToggleWithinTheLimit() {
        #expect(ShelfTile.toggled(.streak, in: [.next]) == [.next, .streak])
        #expect(ShelfTile.toggled(.next, in: [.next, .streak]) == [.streak])
        let full: [ShelfTile] = [.next, .weather, .focus, .today]
        #expect(ShelfTile.toggled(.streak, in: full) == full)
    }
    @Test func tileClock() {
        #expect(ShelfTile.clock(seconds: 59 * 60) == "59m")
        #expect(ShelfTile.clock(seconds: 3 * 3600 + 5 * 60) == "3h 5m")
    }
}
