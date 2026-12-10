import Foundation
import Testing
@testable import ShuaCrewCore

@Suite struct UnlockOffersTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func input(away: Double = 30, shown: Int = 0) -> UnlockOffers.Input { .init(now: now, awayMinutes: away, shownToday: shown) }

    @Test func nothingWithoutARealBreakOrPastTheDailyLimit() {
        var i = input(away: 3); i.lastWork = ("Xcode", "Notch.swift", 40)
        #expect(UnlockOffers.pick(i) == nil)
        i = input(shown: 2); i.lastWork = ("Xcode", "Notch.swift", 40)
        #expect(UnlockOffers.pick(i) == nil)
        i = input(); i.lastWork = ("Xcode", "Notch.swift", 40); i.lastShown = now.addingTimeInterval(-20 * 60)
        #expect(UnlockOffers.pick(i) == nil)
        i = input(); i.lastWork = ("Xcode", "Notch.swift", 40); i.briefing = true
        #expect(UnlockOffers.pick(i) == nil)
        #expect(UnlockOffers.pick(input()) == nil)
    }

    @Test func oneOfferInOrderOfUrgency() {
        var i = input()
        i.lastWork = ("Xcode", "Notch.swift", 40)
        #expect(UnlockOffers.pick(i)?.kind == .resume)
        i.interruptedTask = "Fix login"
        #expect(UnlockOffers.pick(i)?.kind == .task)
        i.meeting = ("Design review", now.addingTimeInterval(35 * 60))
        let m = UnlockOffers.pick(i)
        #expect(m?.kind == .meeting); #expect(m?.detail.hasPrefix("In 35 min") == true)
        i.reminder = ("Call the bank", now.addingTimeInterval(20 * 60))
        #expect(UnlockOffers.pick(i)?.kind == .reminder)
    }

    @Test func skipsWhatIsAlreadyCoveredOrNotWork() {
        var i = input()
        i.meeting = ("Standup", now.addingTimeInterval(4 * 60)) // the regular heads-up covers this
        #expect(UnlockOffers.pick(i) == nil)
        i.meeting = ("Dinner", now.addingTimeInterval(3 * 3600))
        #expect(UnlockOffers.pick(i) == nil)
        i.meeting = nil; i.lastWork = ("Music", "", 50)
        #expect(UnlockOffers.pick(i) == nil)
        i.lastWork = ("Xcode", "", 4)
        #expect(UnlockOffers.pick(i) == nil)
        i.reminder = ("Old", now.addingTimeInterval(-600))
        #expect(UnlockOffers.pick(i) == nil)
    }
}
