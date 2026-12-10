import Foundation
import Testing
@testable import ShuaCrewCore

@Suite struct RewindTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func privateAppsAndWindowsAreNeverKept() {
        var r = Rewind()
        r.add(app: "1Password", window: "Vault", text: "some long words on a screen here", at: t0)
        r.add(app: "Microsoft Outlook", window: "Inbox", text: "some long words on a screen here", at: t0)
        r.add(app: "Safari", window: "Private Browsing — page", text: "some long words on a screen here", at: t0)
        r.add(app: "Safari", window: "Sign in to your account", text: "some long words on a screen here", at: t0)
        r.add(app: "Notes", window: "Ideas", text: "some long words on a screen here", at: t0, extraPrivate: ["Notes"])
        #expect(r.moments.isEmpty)
        r.add(app: "Xcode", window: "Notch.swift", text: "error: cannot find 'foo' in scope", at: t0)
        #expect(r.moments.count == 1)
    }

    @Test func secretsAreDroppedLineByLine() {
        #expect(Rewind.looksSecret("API_KEY=abc"))
        #expect(Rewind.looksSecret("sk-ant1234567890abcdefgh"))
        #expect(Rewind.looksSecret("4242 4242 4242 4242"))
        #expect(Rewind.looksSecret("Your verification code is 123456"))
        #expect(Rewind.looksSecret("a9f8e7d6c5b4a39281706f5e4d3c2b1a0f9e8d7c"))
        #expect(!Rewind.looksSecret("error: cannot find 'foo' in scope"))
        #expect(!Rewind.looksSecret("https://developer.apple.com/documentation/swiftui/view/animation"))
        let kept = Rewind.clean("Build failed\npassword: hunter2\nline 42: unexpected nil")
        #expect(kept == "Build failed\nline 42: unexpected nil")
    }

    @Test func sameScreenStretchesAndOldOnesFallAway() {
        var r = Rewind()
        let text = (1...10).map { "line number \($0) of the file" }.joined(separator: "\n")
        r.add(app: "Xcode", window: "A.swift", text: text, at: t0)
        r.add(app: "Xcode", window: "A.swift", text: text + "\none more line here", at: t0.addingTimeInterval(30))
        #expect(r.moments.count == 1)
        #expect(r.moments[0].to == t0.addingTimeInterval(30))
        r.add(app: "Terminal", window: "zsh", text: "fatal: not a git repository", at: t0.addingTimeInterval(60))
        #expect(r.moments.count == 2)
        r.add(app: "Safari", window: "Docs", text: "View modifiers and animation", at: t0.addingTimeInterval(31 * 60 + 61))
        #expect(r.moments.map(\.app) == ["Safari"]) // older than 30 minutes: gone
    }

    @Test func searchFindsTheLinesNewestFirst() {
        var r = Rewind()
        r.add(app: "Terminal", window: "zsh", text: "npm run build\nerror TS2304: Cannot find name 'foo'\nexit code 2", at: t0)
        r.add(app: "Xcode", window: "A.swift", text: "Build succeeded\nNo issues found here", at: t0.addingTimeInterval(300))
        r.add(app: "Terminal", window: "zsh", text: "swift build\nerror: missing return in closure\ndone", at: t0.addingTimeInterval(600))
        let now = t0.addingTimeInterval(660)
        let hits = r.search("error", now: now)
        #expect(hits.count == 2)
        #expect(hits[0].lines.contains("error: missing return in closure"))
        #expect(hits[1].lines.contains("error TS2304: Cannot find name 'foo'"))
        #expect(r.search("error", minutes: 5, now: now).count == 1)
        #expect(r.search("kubernetes", now: now).isEmpty)
        #expect(r.search("", now: now).first?.moment.app == "Terminal")
    }
}
