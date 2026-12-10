import Testing
@testable import ShuaCrewCore

@Suite struct ClickMatchTests {
    @Test func sameThingInDifferentWordsAgrees() {
        #expect(ClickMatch.compare(expected: "the Send button", found: "Send") == .agrees)
        #expect(ClickMatch.compare(expected: "Sign in", found: "AXButton Signin") == .agrees)
        #expect(ClickMatch.compare(expected: "Settings…", found: "Setting") == .agrees)
    }

    @Test func aDifferentControlDiffers() {
        #expect(ClickMatch.compare(expected: "Send", found: "Delete") == .differs)
        #expect(ClickMatch.compare(expected: "Cancel button", found: "Buy now") == .differs)
    }

    @Test func nothingToCompareIsUnknownNotARefusal() {
        #expect(ClickMatch.compare(expected: "", found: "Send") == .unknown)
        #expect(ClickMatch.compare(expected: "the blue area", found: "") == .unknown)
        #expect(ClickMatch.compare(expected: "the button", found: "Send") == .unknown)
    }

    @Test func saysWhatChanged() {
        let a = ["app": "Safari", "window": "Inbox", "windows": "1", "focus": "", "target": "AXButton Send", "sheet": "0"]
        #expect(ClickMatch.change(before: a, after: a) == nil)
        var b = a; b["window"] = "Sent"
        #expect(ClickMatch.change(before: a, after: b) == "the window is now “Sent”")
        var c = a; c["sheet"] = "1"
        #expect(ClickMatch.change(before: a, after: c) == "a menu or dialog opened")
    }
}
