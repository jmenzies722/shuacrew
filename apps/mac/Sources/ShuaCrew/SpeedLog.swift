import Foundation

/// How fast Shua is, kept for the last 40 questions (memory only): instant commands, time to Shua's first word, and
/// time to a finished answer. Settings shows the medians so a slowdown is spotted early.
@MainActor
final class SpeedLog: ObservableObject {
    static let shared = SpeedLog()
    @Published private(set) var quick: [Int] = []
    @Published private(set) var firstWord: [Int] = []
    @Published private(set) var answer: [Int] = []

    func add(quick ms: Int) { push(&quick, ms) }
    func add(firstWord ms: Int) { push(&firstWord, ms) }
    func add(answer ms: Int) { push(&answer, ms) }

    private func push(_ list: inout [Int], _ ms: Int) {
        list.append(ms)
        if list.count > 40 { list.removeFirst(list.count - 40) }
    }

    static func median(_ list: [Int]) -> Int? {
        guard !list.isEmpty else { return nil }
        return list.sorted()[list.count / 2]
    }

    static func show(_ ms: Int?) -> String {
        guard let ms else { return "–" }
        return ms < 1000 ? "\(ms) ms" : String(format: "%.1f s", Double(ms) / 1000)
    }
}
