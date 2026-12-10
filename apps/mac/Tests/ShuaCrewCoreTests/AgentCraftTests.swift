import Testing
@testable import ShuaCrewCore

@Suite struct AgentCraftTests {
    @Test func planEdits() {
        var p = PlanEdit(["Open Mail", "Find the invoice", "Save the PDF", "File it"])
        #expect(!p.changed); #expect(p.summary == "4 steps")
        p.toggle(2)
        #expect(p.result == ["Open Mail", "Find the invoice", "File it"]); #expect(p.summary == "3 of 4 steps")
        p.moveUp(1)
        #expect(p.result == ["Find the invoice", "Open Mail", "File it"])
        p.moveUp(1); p.moveUp(99) // already first; unknown id
        #expect(p.result.first == "Find the invoice"); #expect(p.changed)
        p.toggle(2)
        #expect(p.result.count == 4)
    }

    @Test func teachingKeepsWhatYouDidNotWhatYouTyped() {
        var t = TeachLog()
        t.add(.app("Mail")); t.add(.click(label: "Download", role: "button")); t.add(.app("Mail"))
        t.add(.typed(5)); t.add(.typed(9)); t.add(.shortcut(TeachLog.keys(control: false, option: false, shift: true, command: true, key: "n")))
        t.add(.app("1Password")); t.add(.click(label: "Bank login", role: "row")); t.add(.typed(12)); t.add(.shortcut("⌘C"))
        t.add(.app("Finder")); t.add(.click(label: "", role: "")); t.add(.click(label: "token=abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGH", role: "text")); t.add(.typed(1)); t.finish()
        #expect(t.steps == ["Switched to Mail", "In Mail: clicked “Download” (button)", "Typed 14 characters", "Pressed ⇧⌘N",
                            "Switched to 1Password (private: nothing there was recorded)", "Switched to Finder", "In Finder: clicked a spot",
                            "In Finder: clicked something (name hidden)", "Typed 1 character"])
        #expect(TeachLog.role("AXMenuItem") == "menu item"); #expect(TeachLog.role("AXWeird") == "")
        var long = TeachLog()
        for i in 0..<200 { long.add(.shortcut("⌘\(i)")) }
        #expect(long.steps.count == TeachLog.limit); #expect(long.full)
    }

    @Test func streaksAndTrophies() {
        var s = Streaks()
        for d in ["2026-12-01", "2026-12-02", "2026-12-03", "2026-12-05", "2026-12-06"] { s.mark(d) }
        let again = s.mark("2026-12-06")
        #expect(!again)
        #expect(s.best == 3)
        #expect(s.current(today: "2026-12-06") == 2); #expect(s.current(today: "2026-12-07") == 2); #expect(s.current(today: "2026-12-09") == 0)
        var y = Streaks(); y.mark("2026-12-31"); y.mark("2027-01-01")
        #expect(y.current(today: "2027-01-01") == 2)
        let got = Trophy.earned(best: s.best, days: s.days.count, asks: 120, skills: 0, drills: 2, nights: 1).map(\.id)
        #expect(got == ["first", "three", "asks100", "nightshift"])
        #expect(Trophy.earned(best: 0, days: 0, asks: 0, skills: 0, drills: 0, nights: 0).isEmpty)
    }

    @Test func petWatchesWandersAndSleeps() {
        #expect(Pet.state(idle: 3) == .watching); #expect(Pet.state(idle: 60) == .bored); #expect(Pet.state(idle: 400) == .asleep)
        #expect(Pet.look(pointerX: 100, mid: 700, reach: 500) == -1)
        #expect(Pet.look(pointerX: 700, mid: 700, reach: 500) == 0)
        #expect(Pet.look(pointerX: 912, mid: 700, reach: 500) == 0.4)
        #expect(Pet.look(pointerX: 5000, mid: 700, reach: 500) == 1); #expect(Pet.look(pointerX: 1, mid: 0, reach: 0) == 0)
        #expect(Pet.wander(at: 0) == 0); #expect(Pet.wander(at: 3) == -0.8); #expect(Pet.wander(at: 10.1) == 0.8)
    }

    @Test func musicFollowsTheWork() {
        #expect(WorkKind.pick(app: "Xcode", hour: 10) == .deep)
        #expect(WorkKind.pick(app: "Mail", hour: 10) == .admin)
        #expect(WorkKind.pick(app: "Figma", hour: 15) == .creative)
        #expect(WorkKind.pick(app: "Xcode", hour: 23) == .lateNight)
        #expect(WorkKind.pick(app: "zoom.us", hour: 23) == .meeting)
        #expect(WorkKind.pick(app: "Chess", hour: 10) == .other)
        #expect(WorkKind.settled([.deep, .admin, .deep, .other, .deep]) == .deep)
        #expect(WorkKind.settled([.deep, .deep, .deep, .meeting]) == .meeting)
        #expect(WorkKind.settled([.other, .other]) == .other)
        #expect(WorkKind.deep.search.contains("focus"))
    }
}
