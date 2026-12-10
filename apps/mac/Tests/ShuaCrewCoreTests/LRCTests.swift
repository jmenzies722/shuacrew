import Testing
@testable import ShuaCrewCore

@Suite struct LRCTests {
    @Test func parsesAndFindsTheLine() {
        let l = LRC("[ar:Someone]\n[00:12.50] First line\n[00:20.00][01:05.00] Chorus\n[00:30.00]\n[00:15.00] Second line")
        #expect(l.lines.map(\.text) == ["First line", "Second line", "Chorus", "", "Chorus"])
        #expect(l.lines.first?.time == 12.5)
        #expect(l.index(at: 3) == nil)
        #expect(l.index(at: 12.5) == 0)
        #expect(l.index(at: 21) == 2)
        #expect(l.index(at: 200) == 4)
    }
}
