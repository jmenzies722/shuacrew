import Foundation
import Testing
@testable import ShuaCrewCore

@Suite struct DockLayoutTests {
    func tile(_ path: String, _ label: String, folder: Bool = false) -> [String: Any] {
        ["tile-type": folder ? "directory-tile" : "file-tile", "GUID": 7,
         "tile-data": ["file-label": label, "book": Data([1, 2]), "file-data": ["_CFURLString": URL(fileURLWithPath: path, isDirectory: true).absoluteString, "_CFURLStringType": 15]]]
    }
    var dock: DockLayout {
        DockLayout(["persistent-apps": [tile("/Applications/Safari.app", "Safari"), tile("/Applications/Slack.app", "Slack"), tile("/Applications/Notion.app", "Notion")],
                    "persistent-others": [tile("/Users/me/Downloads", "Downloads", folder: true)], "tilesize": 48, "mod-count": 9])
    }

    @Test func readsTiles() {
        #expect(dock.apps.map(\.label) == ["Safari", "Slack", "Notion"])
        #expect(dock.apps[0].path == "/Applications/Safari.app")
        #expect(dock.others.first?.folder == true)
    }

    @Test func addRemoveMove() {
        var d = dock
        let added = d.add(path: "/Applications/Xcode.app", at: 0), again = d.add(path: "/Applications/Xcode.app")
        #expect(added && !again)
        #expect(d.apps.first?.label == "Xcode")
        let gone = d.remove("slack"), moved = d.move("notion", to: 0)
        #expect(gone?.label == "Slack" && moved)
        #expect(d.apps.map(\.label) == ["Notion", "Xcode", "Safari"])
        #expect(d.domain["mod-count"] as? Int == 9) // the rest of the Dock's settings survive
    }

    @Test func profilesKeepExistingTiles() {
        var d = dock
        var p = DockProfile(name: "Coding", from: d)
        p.apps = ["/Applications/Notion.app/", "/Applications/Xcode.app"]
        p.size = 300; p.position = "left"
        p.apply(to: &d)
        #expect(d.apps.map(\.label) == ["Notion", "Xcode"])
        // The kept tile is the Dock's own, untouched (bookmark and all).
        let first = (d.domain["persistent-apps"] as? [[String: Any]])?.first?["tile-data"] as? [String: Any]
        #expect(first?["book"] as? Data == Data([1, 2]))
        #expect(d.size == 128 && d.position == "left")
    }

    @Test func findsBySpokenName() {
        #expect(dock.index(of: "sla") == 1)
        #expect(dock.index(of: "") == nil)
        #expect(dock.index(of: "photoshop") == nil)
    }
}
