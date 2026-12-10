import Testing
@testable import ShuaCrewCore

@Suite struct WorkAwareTests {
    @Test func onlyYourOwnOpeningTakesTheKeyboard() {
        #expect(WorkAware.takesKeyboard(.youOpenedIt, enabled: true))
        for why in [WorkAware.Opening.spokenAsk, .nudge, .confirm, .card] { #expect(!WorkAware.takesKeyboard(why, enabled: true)) }
        #expect(WorkAware.takesKeyboard(.nudge, enabled: false)) // switched off: as before
    }

    @Test func noPeekWhileDraggingOrTyping() {
        #expect(WorkAware.mayPeek(buttonDown: false, sinceKey: 5, enabled: true))
        #expect(!WorkAware.mayPeek(buttonDown: true, sinceKey: 5, enabled: true))
        #expect(!WorkAware.mayPeek(buttonDown: false, sinceKey: 0.4, enabled: true))
        #expect(WorkAware.mayPeek(buttonDown: true, sinceKey: 0, enabled: false))
        #expect(WorkAware.peekDelay(0.02, enabled: true) == 0.28)
        #expect(WorkAware.peekDelay(0.5, enabled: true) == 0.5)
        #expect(WorkAware.peekDelay(0.02, enabled: false) == 0.02)
    }

    @Test func threeQuickKeysMeanBackToWork() {
        var t = WorkAware.Typing()
        let quick = [t.key(at: 0), t.key(at: 0.3), t.key(at: 0.6)]
        #expect(quick == [false, false, true])
        var slow = WorkAware.Typing() // a stray shortcut now and then
        let stray = [slow.key(at: 0), slow.key(at: 1.5), slow.key(at: 3)]
        #expect(stray == [false, false, false])
        t.reset()
        let again = t.key(at: 1)
        #expect(!again)
    }

    @Test func tucksOnlyWhenYouAreNotUsingIt() {
        var s = WorkAware.Showing(); s.open = true
        #expect(WorkAware.shouldTuck(s, enabled: true))
        #expect(!WorkAware.shouldTuck(s, enabled: false))
        var k = s; k.hasKeyboard = true; #expect(!WorkAware.shouldTuck(k, enabled: true))
        var p = s; p.pointerInside = true; #expect(!WorkAware.shouldTuck(p, enabled: true))
        var c = s; c.confirmWaiting = true; #expect(!WorkAware.shouldTuck(c, enabled: true))
        var f = s; f.files = true; #expect(!WorkAware.shouldTuck(f, enabled: true))
        var g = WorkAware.Showing(); g.glance = true; #expect(WorkAware.shouldTuck(g, enabled: true))
        #expect(!WorkAware.shouldTuck(WorkAware.Showing(), enabled: true))
    }
}
