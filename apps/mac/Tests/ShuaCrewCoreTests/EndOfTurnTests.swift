import XCTest
@testable import ShuaCrewCore

final class EndOfTurnTests: XCTestCase {
    func testNoVerdictKeepsTheOldRule() {
        XCTAssertFalse(EndOfTurn.finish(quiet: 1.0, voiced: false, hasWords: true, verdict: nil, patience: 8))
        XCTAssertTrue(EndOfTurn.finish(quiet: 1.2, voiced: false, hasWords: true, verdict: nil, patience: 8))
        XCTAssertFalse(EndOfTurn.finish(quiet: 1.2, voiced: true, hasWords: true, verdict: nil, patience: 8))
        XCTAssertTrue(EndOfTurn.finish(quiet: 2.7, voiced: true, hasWords: true, verdict: nil, patience: 8))
    }

    func testDoneEndsEarly() {
        XCTAssertTrue(EndOfTurn.finish(quiet: 0.6, voiced: false, hasWords: true, verdict: .done, patience: 8))
        XCTAssertFalse(EndOfTurn.finish(quiet: 0.4, voiced: false, hasWords: true, verdict: .done, patience: 8))
        // Still talking: not yet, however sure the judge is.
        XCTAssertFalse(EndOfTurn.finish(quiet: 0.6, voiced: true, hasWords: true, verdict: .done, patience: 8))
    }

    func testMoreWaitsLonger() {
        XCTAssertFalse(EndOfTurn.finish(quiet: 1.5, voiced: false, hasWords: true, verdict: .more, patience: 8))
        XCTAssertTrue(EndOfTurn.finish(quiet: 2.5, voiced: false, hasWords: true, verdict: .more, patience: 8))
    }

    func testNothingSaidUsesPatience() {
        XCTAssertFalse(EndOfTurn.finish(quiet: 3, voiced: false, hasWords: false, verdict: .done, patience: 5))
        XCTAssertTrue(EndOfTurn.finish(quiet: 5.1, voiced: false, hasWords: false, verdict: nil, patience: 5))
    }
}
