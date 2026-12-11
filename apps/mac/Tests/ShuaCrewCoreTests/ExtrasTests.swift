import Foundation
import Testing
@testable import ShuaCrewCore

@Suite struct ExtrasTests {
    @Test func batteryAlertsOnceEachWay() {
        #expect(Glance.batteryAlert(percent: 20, charging: false, last: 21) == 20)
        #expect(Glance.batteryAlert(percent: 19, charging: false, last: 20) == nil)
        #expect(Glance.batteryAlert(percent: 9, charging: false, last: 11) == 10)
        #expect(Glance.batteryAlert(percent: 9, charging: true, last: 11) == nil)
        #expect(Glance.batteryAlert(percent: 20, charging: false, last: nil) == nil)
    }
    @Test func podsBattery() {
        let json = #"{"SPBluetoothDataType":[{"device_connected":[{"Shua Airpods":{"device_batteryLevelLeft":"80%","device_batteryLevelRight":"85%","device_batteryLevelCase":"60%"}}],"device_not_connected":[{"Mouse":{}}]}]}"#
        #expect(Glance.pods(json: Data(json.utf8), named: "Shua Airpods") == "L 80% · R 85% · Case 60%")
        #expect(Glance.pods(json: Data(json.utf8), named: "Mouse") == nil)
    }
    @Test func rainInTheHour() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let at = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 15, minute: 40))!
        #expect(Glance.rain(times: ["2026-12-10T14:00", "2026-12-10T15:00"], chances: [10, 70], at: at, calendar: cal) == 70)
        #expect(Glance.rainLine(chance: 70, event: "Dentist") == "70% chance of rain around Dentist")
        #expect(Glance.rainLine(chance: 30, event: "Dentist") == nil)
    }
    @Test func handoff() {
        #expect(Glance.handoffAsk("https://swift.org/blog").contains("short version"))
        #expect(Glance.handoffAsk("Table for 4 at 8").contains("most useful thing"))
    }
    @Test func meetingNeedsTwoLooks() {
        var m = MeetingMode(); let t = Date(timeIntervalSince1970: 0)
        #expect(m.tick(inCall: true, now: t) == nil)
        #expect(m.tick(inCall: true, now: t) == .started)
        #expect(m.tick(inCall: false, now: t.addingTimeInterval(600)) == nil)
        #expect(m.tick(inCall: true, now: t.addingTimeInterval(605)) == nil) // a blip isn't the end
        #expect(m.tick(inCall: false, now: t.addingTimeInterval(1200)) == nil)
        #expect(m.tick(inCall: false, now: t.addingTimeInterval(1205)) == .ended(minutes: 20))
    }
    @Test func weekWrap() {
        let days = [WeekWrap.Day(date: "2026-12-08", seconds: ["Xcode": 7200, "Safari": 1800], asks: 4, songs: ["Lo Mein — Lil Uzi Vert", "XO Tour Llif3 — Lil Uzi Vert"]),
                    WeekWrap.Day(date: "2026-12-09", seconds: ["Xcode": 3600], asks: 2, songs: ["Nights — Frank Ocean"])]
        let rows = WeekWrap.rows(days, streak: 5)
        #expect(rows.map(\.title) == ["3 h 30 min at the Mac", "Xcode", "Safari", "Shua helped 6 times", "3 songs", "5 days in a row"])
        #expect(rows[4].detail == "Most played: Lil Uzi Vert")
        #expect(WeekWrap.rows([WeekWrap.Day(date: "x", seconds: ["A": 60])], streak: 0).isEmpty)
        #expect(WeekWrap.due(weekday: 1, hour: 17, shown: "", today: "d")); #expect(!WeekWrap.due(weekday: 2, hour: 18, shown: "", today: "d")); #expect(!WeekWrap.due(weekday: 1, hour: 18, shown: "d", today: "d"))
    }
    @Test func quickWords() {
        #expect(QuickCommand.parse("Note that the landlord called about the Boiler") == .note("the landlord called about the Boiler"))
        #expect(QuickCommand.parse("take a note: buy filters and tape") == .note("buy filters and tape"))
        #expect(QuickCommand.parse("focus for 50 minutes") == .focus(minutes: 50)); #expect(QuickCommand.parse("pomodoro") == .focus(minutes: 25))
        #expect(QuickCommand.parse("focus music") == nil)
        #expect(QuickCommand.parse("guest mode") == .guest(true)); #expect(QuickCommand.parse("turn off guest mode") == .guest(false))
        #expect(QuickCommand.parse("what's left today?") == .day)
        #expect(QuickNoteText.html("Buy <filters>", app: "Safari", window: "Amazon", when: "Thu 3:00 pm").contains("in Safari — Amazon"))
    }

    @Test func tipsAndChips() {
        #expect(QuickCommand.parse("What can I say?") == .tips)
        #expect(QuickCommand.parse("help") == .tips)
        let a = Tips.chips(day: 10), b = Tips.chips(day: 11)
        #expect(a.count == 6 && Set(a.map(\.text)).count == 6)
        #expect(a[0].text == b[0].text && a.map(\.text) != b.map(\.text))
        for d in 0..<8 { #expect(Set(Tips.chips(day: d).map(\.text)).count == 6) }
    }

    @Test func eveningCountsCallsAndNotes() {
        var t = DayTally(day: "2026-12-10"); t.add(app: "Xcode", seconds: 3600, day: "2026-12-10"); t.meetings = 2; t.notes = 1
        #expect(DayReview.rows(t, asks: 0, tomorrow: nil)[0].detail == "Most of it in Xcode · 2 calls · 1 note")
        let old = try? JSONDecoder().decode(DayTally.self, from: Data(#"{"day":"2026-12-09","seconds":{},"shown":false}"#.utf8))
        #expect(old?.meetings == nil && old != nil)
    }

    @Test func quietMicStillFillsTheWave() {
        var quiet = WaveGain(), loud = WaveGain()
        var q: Float = 0, l: Float = 0
        for _ in 0..<60 { q = quiet.apply(0.03); l = loud.apply(0.6) }
        #expect(q > 0.55 && l > 0.9)          // both fill it once the scale has settled
        #expect(quiet.apply(0.005) == 0)        // room noise stays flat
        var g = WaveGain(); _ = g.apply(0.9)
        for _ in 0..<400 { _ = g.apply(0.05) }  // a cough doesn't flatten what follows for long
        #expect(g.apply(0.05) > 0.6)
    }

    @Test func spokenAsksStayMinimal() {
        #expect(!WorkAware.opensChat(spoken: true, minimal: true, muted: false))
        #expect(WorkAware.opensChat(spoken: true, minimal: true, muted: true))   // muted: the chat is the only answer
        #expect(WorkAware.opensChat(spoken: false, minimal: true, muted: false)) // typed: you opened it
        #expect(WorkAware.opensChat(spoken: true, minimal: false, muted: false))
    }

    @Test func heyShua() {
        #expect(HeyShua.match("Hey Shua what's the weather") == "what's the weather")
        #expect(HeyShua.match("so anyway hey, Schwa. Play some music") == "Play some music")
        #expect(HeyShua.match("Hey Shua") == "")
        #expect(HeyShua.match("hey shoe a set a timer") == "set a timer")
        #expect(HeyShua.match("hey sure, what's the weather") == nil)
        #expect(HeyShua.match("I told Shua about it") == nil)
        #expect(HeyShua.match("hey Shua one thing hey Shua what time is it") == "what time is it")
    }

    @Test func talkingOverShua() {
        let spoken = "Tomorrow starts cool at 41 degrees and climbs to 55 by the afternoon, with no rain expected."
        #expect(BargeIn.novel(heard: "tomorrow starts cool at 41 degrees and climbs", spoken: spoken) == nil)
        #expect(BargeIn.novel(heard: "tomorrow starts cold at 41 degrees", spoken: spoken) == nil)          // one misheard word isn't you
        #expect(BargeIn.novel(heard: "tomorrow starts cool wait what about Saturday", spoken: spoken) == "wait what about Saturday")
        #expect(BargeIn.novel(heard: "stop", spoken: spoken) == nil)                                           // too short to be sure
        #expect(BargeIn.novel(heard: "okay stop please", spoken: spoken) == "okay stop please")
        // 2026-12-10: Shua said an amount and an address; the recognizer heard them its own way and took them for you.
        let money = "Yes, $8.96: your Cash App Borrow payment, set for 8 AM tomorrow. Did you want a reminder, or was there more to that?"
        #expect(BargeIn.novel(heard: "eight dollars and 96", spoken: money) == nil)
        #expect(BargeIn.novel(heard: "yes eight dollars and ninety six your cash app borrow payment", spoken: money) == nil)
        #expect(BargeIn.novel(heard: "Write eight dollars and 96", spoken: "Right, $8.96, due tomorrow at 8 AM.") == nil)
        let mail = "Yes, I can search your Gmail (jmenzies722@gmail.com). What should I look for?"
        #expect(BargeIn.novel(heard: "JNZ 722@gmail.com which should I", spoken: mail) == nil)
        #expect(BargeIn.novel(heard: "you're eight dollars and", spoken: money) == nil)
        #expect(BargeIn.novel(heard: "which should I", spoken: mail) == nil)                                   // filler alone is never you
        #expect(BargeIn.novel(heard: "For JNZ 722 look for anything that needs my attention", spoken: mail)?.hasSuffix("anything that needs my attention") == true)
        #expect(BargeIn.novel(heard: "set for 8 AM tomorrow no cancel that payment", spoken: money)?.contains("cancel that") == true)
        #expect(BargeIn.echo(heard: "eight dollars and 96", spoken: "Right, $8.96, due tomorrow at 8 AM. Say remind me and I'll nudge you at 7:30."))
    }

    @Test func ownVoiceIsNotAQuestion() {
        let spoken = "Tomorrow starts cool at 41 degrees and climbs to 55 by the afternoon, with no rain expected."
        #expect(BargeIn.echo(heard: "no rain expected", spoken: spoken))
        #expect(BargeIn.echo(heard: "climbs to 55 by the after noon with no rain expected", spoken: spoken))
        #expect(!BargeIn.echo(heard: "no", spoken: spoken))
        #expect(!BargeIn.echo(heard: "what about Saturday", spoken: spoken))
        #expect(!BargeIn.echo(heard: "and the rain on Sunday morning", spoken: spoken))
    }

    @Test func wordsWhisperShouldKnow() {
        let profile = "# This Mac\n## Apps\n- Most used: Xcode, Linear, Arc Browser, 1Password\n## Folders\n- Secret Project\n## People\n- Priya Raman, Devon (devon@example.com)\n"
        #expect(HeyShua.vocabulary(profile: profile) == ["Most used", "Xcode", "Linear", "Arc Browser", "Priya Raman", "Devon"])
        #expect(HeyShua.greeted("Hey you up what time is it"))
        #expect(!HeyShua.greeted("they went home"))
    }
}
