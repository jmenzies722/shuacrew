import Testing
@testable import ShuaCrewCore

@Suite struct DayReviewTests {
    @Test func aNewDayStartsOver() {
        var t = DayTally(day: "2026-12-10")
        t.add(app: "Xcode", seconds: 600, day: "2026-12-10"); t.add(app: "Xcode", seconds: 300, day: "2026-12-10"); t.add(app: "Safari", seconds: 120, day: "2026-12-10")
        #expect(t.total == 1020)
        #expect(t.top.map(\.app) == ["Xcode", "Safari"])
        t.shown = true
        t.add(app: "Notes", seconds: 15, day: "2026-12-11")
        #expect(t.seconds == ["Notes": 15])
        #expect(!t.shown)
    }

    @Test func dueOnceInTheEveningAfterARealDay() {
        var t = DayTally(day: "d"); t.add(app: "Xcode", seconds: 3 * 3600, day: "d")
        #expect(!DayReview.due(hour: 17, minute: 0, tally: t, today: "d"))
        #expect(DayReview.due(hour: 18, minute: 30, tally: t, today: "d"))
        #expect(DayReview.due(hour: 22, minute: 59, tally: t, today: "d"))
        #expect(!DayReview.due(hour: 23, minute: 0, tally: t, today: "d"))
        #expect(!DayReview.due(hour: 19, minute: 0, tally: t, today: "e")) // yesterday's tally
        t.shown = true
        #expect(!DayReview.due(hour: 19, minute: 0, tally: t, today: "d"))
        var short = DayTally(day: "d"); short.add(app: "Xcode", seconds: 600, day: "d")
        #expect(!DayReview.due(hour: 19, minute: 0, tally: short, today: "d"))
    }

    @Test func rowsReadWell() {
        var t = DayTally(day: "d")
        t.add(app: "Xcode", seconds: 2 * 3600 + 15 * 60, day: "d"); t.add(app: "Safari", seconds: 45 * 60, day: "d"); t.add(app: "Notes", seconds: 20, day: "d")
        let rows = DayReview.rows(t, asks: 1, tomorrow: "Dentist at 9:00")
        #expect(rows[0].title == "3 h at the Mac"); #expect(rows[0].detail == "Most of it in Xcode")
        #expect(rows[1].title == "Xcode"); #expect(rows[1].detail.hasPrefix("2 h 15 min · 75%"))
        #expect(rows.map(\.title) == ["3 h at the Mac", "Xcode", "Safari", "Shua helped 1 time", "Tomorrow"]) // Notes: under a minute
        #expect(rows.last?.detail == "Dentist at 9:00")
        #expect(DayReview.rows(t, asks: 0, tomorrow: nil).last?.detail.hasPrefix("Nothing due") == true)
        let full = DayReview.rows(t, asks: 1, tomorrow: nil, streak: 5, trophies: ["A full week"])
        #expect(full.map(\.title) == ["3 h at the Mac", "Xcode", "Shua helped 1 time", "5 days in a row", "New trophy: A full week", "Tomorrow"])
        #expect(DayReview.rows(t, asks: 0, tomorrow: nil, streak: 1).count == 4) // a one-day streak isn't a streak
        #expect(DayReview.clock(59 * 60) == "59 min"); #expect(DayReview.clock(3600) == "1 h")
    }
}
