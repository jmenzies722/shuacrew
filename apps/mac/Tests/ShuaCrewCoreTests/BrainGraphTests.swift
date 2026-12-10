import Foundation
import Testing
@testable import ShuaCrewCore

@Suite struct BrainGraphTests {
    var sources: BrainGraph.Sources {
        var s = BrainGraph.Sources()
        s.owner = "Josh"
        s.memory = ["Josh's go-to coffee is an iced oat latte.", "Prefers short answers."]
        s.profile = """
        # This Mac
        ## This Mac
        - Apple M1 Pro (MacBookPro18,1), macOS 27.2.0, 32 GB memory
        ## Apps
        - In the Dock (favourites): Messages, Calendar, Safari
        ## Folders & projects
        - ~/Desktop: 1 items
        - Code projects (git), most recently touched first:
          - ~/Code/personal/shuacrew-notch (2026-12-09)
          - ~/Code/personal/ledger (2026-12-01)
        ## People
        - The owner: Josh M
        - 95 contacts, e.g. Mike Charles, Dre (Barber), Kash…
        """
        s.chats = [("Why is the sky blue?", "Rayleigh scattering.", Date(timeIntervalSince1970: 1_800_000_000))]
        s.learning = [("SwiftUI basics", [("Views", true, nil), ("State", false, nil)], Date(timeIntervalSince1970: 1_790_000_000))]
        return s
    }

    @Test func buildsBranchesFromEverySource() {
        let g = BrainGraph.build(sources)
        let hubs = g.nodes.filter { $0.isHub && $0.id != "you" }.map(\.label)
        #expect(hubs == ["Memories", "People", "Projects", "Apps", "Learning", "Chats", "This Mac"])
        #expect(g.nodes.filter { $0.branch == "People" && !$0.isHub }.map(\.label) == ["Mike Charles", "Dre (Barber)", "Kash"])
        #expect(g.nodes.filter { $0.branch == "Projects" && !$0.isHub }.map(\.label) == ["shuacrew-notch", "ledger"])
        #expect(g.nodes.filter { $0.branch == "Apps" && !$0.isHub }.count == 3)
        #expect(g.nodes.first { $0.branch == "Learning" && !$0.isHub }?.detail.contains("1 of 2") == true)
    }

    @Test func everyLeafHangsOffItsHubAndNothingSitsOnTheCentre() {
        let g = BrainGraph.build(sources)
        #expect(g.edges.count == g.nodes.count - 1)
        for n in g.nodes where n.id != "you" { #expect(hypot(n.x, n.y) > 150) }
    }

    @Test func searchFindsLabelsAndDetails() {
        let g = BrainGraph.build(sources)
        #expect(g.matching("latte").count == 1)
        #expect(g.matching("rayleigh").count == 1)
        #expect(g.matching(" ").isEmpty)
    }

    @Test func emptyBrainIsJustYou() {
        #expect(BrainGraph.build(.init()).nodes.count == 1)
    }

    @Test func connectorsAndCalendarAreReal() {
        var src = BrainGraph.Sources()
        src.connectors = [("Gmail", "connected", 12), ("Notion", "pending", 0)]
        src.events = [("Standup", Date(), "Work")]
        let g = BrainGraph.build(src)
        let apps = g.nodes.filter { $0.branch == "Connected apps" && !$0.isHub }.map(\.label)
        #expect(apps == ["Gmail"]) // Notion still needs signing in: not shown
        #expect(g.nodes.contains { $0.branch == "Calendar" && $0.label == "Standup" })
        // Nothing invented: an empty source makes no branch.
        #expect(!BrainGraph.build(BrainGraph.Sources()).nodes.contains { $0.branch == "Connected apps" })
    }

    @Test func weekCountsOnlyTheLastSevenDays() {
        var s = sources
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        s.chats = [("Old question", "Old", now.addingTimeInterval(-10 * 86_400)),
                   ("New question", "New", now.addingTimeInterval(-3600)),
                   ("Yesterday's question", "Yes", now.addingTimeInterval(-86_400))]
        s.memoryDate = now // shared file date: never counted as new
        let w = BrainGraph.build(s).week(now: now)
        #expect(w.counts.first?.branch == "Chats")
        #expect(w.counts.first?.count == 2)
        #expect(w.newest.first?.label == "New question")
        #expect(!w.newest.contains { $0.branch == "Memories" })
    }
}
