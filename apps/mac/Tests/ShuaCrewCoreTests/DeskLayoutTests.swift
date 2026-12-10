import Testing
@testable import ShuaCrewCore

@Suite struct DeskLayoutTests {
    let screen = DeskLayout.Rect(x: 0, y: 38, w: 1728, h: 1000)
    func inside(_ r: DeskLayout.Rect) -> Bool { r.x >= screen.x && r.y >= screen.y && r.x + r.w <= screen.x + screen.w + 0.5 && r.y + r.h <= screen.y + screen.h + 0.5 }
    func overlap(_ a: DeskLayout.Rect, _ b: DeskLayout.Rect) -> Bool { a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h }

    @Test func styleFollowsTheCount() {
        #expect(DeskLayout.style(for: 1) == .focus); #expect(DeskLayout.style(for: 2) == .split); #expect(DeskLayout.style(for: 5) == .grid)
    }

    @Test func everyLayoutStaysOnScreenAndNeverOverlaps() {
        for style in DeskLayout.Style.allCases {
            for n in 1...8 {
                let frames = DeskLayout.arrange(style, count: n, in: screen)
                #expect(frames.allSatisfy(inside))
                for (i, a) in frames.enumerated() { for b in frames[(i + 1)...] { #expect(!overlap(a, b)) } }
            }
        }
        #expect(DeskLayout.arrange(.grid, count: 9, in: screen).count == 6)
        #expect(DeskLayout.arrange(.grid, count: 3, in: screen).count == 3)
        #expect(DeskLayout.arrange(.focus, count: 4, in: screen).count == 1)
        #expect(DeskLayout.arrange(.split, count: 0, in: screen).isEmpty)
    }

    @Test func focusIsCentred() {
        let f = DeskLayout.arrange(.focus, count: 1, in: screen)[0]
        #expect(abs((f.x + f.w / 2) - (screen.x + screen.w / 2)) <= 1)
    }

    @Test func savedWindowsFindTheirWindowAgain() {
        let r = DeskLayout.Rect(x: 1, y: 2, w: 3, h: 4), q = DeskLayout.Rect(x: 9, y: 9, w: 9, h: 9)
        let saved = [DeskLayout.Win(app: "Xcode", title: "Notch.swift", frame: r), .init(app: "Safari", title: "Docs", frame: q), .init(app: "Figma", title: "x", frame: q)]
        let now = [DeskLayout.Win(app: "Safari", title: "Something else", frame: r), .init(app: "Xcode", title: "Other.swift", frame: q), .init(app: "Xcode", title: "Notch.swift", frame: q)]
        let m = DeskLayout.match(saved: saved, now: now)
        #expect(m.count == 2)
        #expect(m.contains { $0.index == 2 && $0.frame == r }) // exact title wins over the first Xcode window
        #expect(m.contains { $0.index == 0 && $0.frame == q }) // same app, new title
    }
}
