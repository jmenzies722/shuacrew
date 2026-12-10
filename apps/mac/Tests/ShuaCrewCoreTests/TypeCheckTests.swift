import Testing
@testable import ShuaCrewCore

@Suite struct TypeCheckTests {
    @Test func judgesWhetherTypingLanded() {
        #expect(TypeCheck.judge(before: "", after: "goku", text: "goku") == .landed)
        #expect(TypeCheck.judge(before: "", after: "", text: "goku") == .nothing)
        #expect(TypeCheck.judge(before: "dragon", after: "dragon", text: "goku") == .nothing)
        #expect(TypeCheck.judge(before: "goku", after: "goku", text: "goku") == .unchanged)
        #expect(TypeCheck.judge(before: nil, after: nil, text: "goku") == .unreadable)
        #expect(TypeCheck.judge(before: nil, after: "other", text: "goku") == .unreadable)
        #expect(TypeCheck.judge(before: nil, after: "goku", text: "goku") == .landed)
    }
}
