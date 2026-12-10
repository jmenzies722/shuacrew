import Testing
@testable import ShuaCrewCore

struct QuickCommandTests {
    @Test func music() {
        #expect(QuickCommand.parse("Pause.") == .media("pause"))
        #expect(QuickCommand.parse("skip this song please") == .media("next"))
        #expect(QuickCommand.parse("Hey Shua, resume") == .media("play"))
        #expect(QuickCommand.parse("previous track") == .media("previous"))
    }

    @Test func volume() {
        #expect(QuickCommand.parse("Volume 30") == .volume(30))
        #expect(QuickCommand.parse("set the volume to 45%") == .volume(45))
        #expect(QuickCommand.parse("turn it up") == .volumeStep(12))
        #expect(QuickCommand.parse("mute") == .mute)
    }

    @Test func timers() {
        #expect(QuickCommand.parse("set a 5 minute timer") == .timer(seconds: 300, label: nil))
        #expect(QuickCommand.parse("timer for 30 seconds") == .timer(seconds: 30, label: nil))
        #expect(QuickCommand.parse("10 minute timer for pasta") == .timer(seconds: 600, label: "Pasta"))
        #expect(QuickCommand.parse("set a timer for an hour") == .timer(seconds: 3600, label: nil))
        #expect(QuickCommand.parse("cancel the timer") == .cancelTimer)
    }

    @Test func apps() {
        #expect(QuickCommand.parse("Open Notion") == .open("notion"))
        #expect(QuickCommand.parse("switch to xcode") == .open("xcode"))
        #expect(QuickCommand.parse("open the file Sam sent") == nil)
        #expect(QuickCommand.parse("open github.com") == nil)
        // Vague: Shua has to ask which one, never guess an app.
        #expect(QuickCommand.parse("Open the thing") == nil)
        #expect(QuickCommand.parse("open it") == nil)
        #expect(QuickCommand.parse("open that thing") == nil)
        #expect(QuickCommand.parse("open this") == nil)
        #expect(QuickCommand.parse("open things") == .open("things"))
    }

    @Test func reminders() {
        #expect(QuickCommand.parse("Remind me in 20 minutes to stretch") == .remind(seconds: 1200, text: "Stretch"))
        #expect(QuickCommand.parse("remind me to drink some water in an hour") == .remind(seconds: 3600, text: "Drink some water"))
        #expect(QuickCommand.parse("remind me in 5 minutes to call mum") == .remind(seconds: 300, text: "Call mum"))
        // No time, or a date/clock time: the brain handles those.
        #expect(QuickCommand.parse("remind me to stretch") == nil)
        #expect(QuickCommand.parse("remind me tomorrow at 9 to stretch") == nil)
        #expect(QuickCommand.parse("remind me in 20 minutes to stretch and then text Sam") == nil)
    }

    @Test func clockAndLook() {
        #expect(QuickCommand.parse("What time is it?") == .time)
        #expect(QuickCommand.parse("dark mode") == .darkMode(true))
        #expect(QuickCommand.parse("Undo that.") == .undo)
        #expect(QuickCommand.parse("put it back") == .undo)
    }

    @Test func anythingMoreGoesToTheBrain() {
        for s in ["pause and tell me who sings this", "what's the weather", "why is the volume so low", "play something chill",
                  "open notion then make a page", "how long is a 5 minute timer", "summarise my email", "who won the game last night"] {
            #expect(QuickCommand.parse(s) == nil, "\(s)")
        }
    }
}
