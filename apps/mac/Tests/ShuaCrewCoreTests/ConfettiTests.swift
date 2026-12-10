import Testing
@testable import ShuaCrewCore

@Suite struct ConfettiTests {
    @Test func burstStartsAtTheNotchFallsAndEnds() {
        let first = Confetti.pieces(at: 0.01, seed: 7, width: 200)
        #expect(first.count == Confetti.count)
        #expect(first.allSatisfy { abs($0.x) <= 110 && $0.y >= 0 && $0.y < 12 })
        let later = Confetti.pieces(at: 1.0, seed: 7, width: 200)
        #expect(zip(first, later).allSatisfy { $1.y > $0.y })           // every piece has fallen
        #expect(later.allSatisfy { $0.y < 420 && abs($0.x) < 330 })     // and is still inside the notch's window
        #expect(Confetti.pieces(at: 1.85, seed: 7, width: 200).allSatisfy { $0.alpha < 0.2 })
        #expect(Confetti.pieces(at: Confetti.seconds, seed: 7, width: 200).isEmpty)
        #expect(Confetti.pieces(at: -1, seed: 7, width: 200).isEmpty)
    }

    @Test func sameSeedSameBurstDifferentSeedDifferentBurst() {
        #expect(Confetti.pieces(at: 0.7, seed: 3, width: 200) == Confetti.pieces(at: 0.7, seed: 3, width: 200))
        #expect(Confetti.pieces(at: 0.7, seed: 3, width: 200) != Confetti.pieces(at: 0.7, seed: 4, width: 200))
    }
}
