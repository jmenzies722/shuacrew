import Foundation
import Testing
@testable import ShuaCrewCore

private func samples(pitch: Double, pupilY: Double, n: Int = 10) -> [GazeSample] {
    (0..<n).map { i in
        let w = Double(i % 3 - 1) * 0.01
        return GazeSample(pitch: pitch + w, yaw: w, pupilY: pupilY + w, pupilX: 0.5 + w)
    }
}

@Suite struct GazeCalibrationTests {
    let notch = samples(pitch: 0.05, pupilY: 0.62)
    let work = samples(pitch: -0.25, pupilY: 0.42)

    @Test func learnsTwoLooks() throws {
        let c = try #require(GazeCalibration(notch: notch, screen: work))
        #expect(c.looking(GazeSample(pitch: 0.04, yaw: 0, pupilY: 0.6, pupilX: 0.5)))
        #expect(!c.looking(GazeSample(pitch: -0.24, yaw: 0, pupilY: 0.43, pupilX: 0.5)))
    }

    @Test func headTurnedAwayIsNotLooking() throws {
        let c = try #require(GazeCalibration(notch: notch, screen: work))
        #expect(!c.looking(GazeSample(pitch: 0.05, yaw: 0.6, pupilY: 0.62, pupilX: 0.5)))
    }

    @Test func refusesLooksTooAlike() {
        #expect(GazeCalibration(notch: samples(pitch: 0, pupilY: 0.5), screen: samples(pitch: 0.01, pupilY: 0.51)) == nil)
    }

    @Test func refusesTooFewFrames() {
        #expect(GazeCalibration(notch: Array(notch.prefix(2)), screen: work) == nil)
    }

    @Test func survivesRoundTrip() throws {
        let c = try #require(GazeCalibration(notch: notch, screen: work))
        let back = try JSONDecoder().decode(GazeCalibration.self, from: JSONEncoder().encode(c))
        #expect(back == c)
    }
}

@Suite struct GazeDwellTests {
    let t0 = Date(timeIntervalSince1970: 1000)

    @Test func firesOnceAfterDwell() {
        var d = GazeDwell(dwell: 0.6)
        var fires = 0
        for i in 0...10 { if d.feed(true, at: t0.addingTimeInterval(Double(i) * 0.1)) { fires += 1 } }
        #expect(fires == 1)
        #expect(d.charge == 1)
    }

    @Test func aGlanceDoesNotFire() {
        var d = GazeDwell(dwell: 0.6)
        var fired = false
        for i in 0...3 { fired = fired || d.feed(true, at: t0.addingTimeInterval(Double(i) * 0.1)) }
        for i in 4...10 { fired = fired || d.feed(false, at: t0.addingTimeInterval(Double(i) * 0.1)) }
        #expect(!fired)
        #expect(d.charge == 0)
    }

    @Test func rearmsOnlyAfterLookingAway() {
        var d = GazeDwell(dwell: 0.6)
        var fires = 0
        var t = 0.0
        func step(_ on: Bool) { if d.feed(on, at: t0.addingTimeInterval(t)) { fires += 1 }; t += 0.1 }
        for _ in 0..<10 { step(true) }   // fires
        for _ in 0..<2 { step(false) }   // brief flicker: still not re-armed
        for _ in 0..<10 { step(true) }
        #expect(fires == 1)
        for _ in 0..<6 { step(false) }   // fully away
        for _ in 0..<10 { step(true) }
        #expect(fires == 2)
    }
}
