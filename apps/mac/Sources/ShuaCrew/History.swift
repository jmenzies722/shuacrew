import Foundation

/// Every exchange with Shua, kept on this Mac (~/.shuacrew/history.json, only you can read it) so the notch can stay
/// small: it shows the latest answer, and the app's Chats page has the whole history, searchable.
@MainActor
final class ChatHistory: ObservableObject {
    static let shared = ChatHistory()
    static let file = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".shuacrew/history.json")

    struct Item: Codable, Identifiable, Equatable {
        var id = UUID()
        var asked: String
        var reply: String
        var date: Date
        var steps: [String] = []
        var spoken = false
        var looked = false
        var onLock = false
        var failed: String?
        var ms: Int?
        var cards: [AnswerCard]?
        /// What Shua searched and read, and auto mode's pick: kept so Chats shows an old answer as the notch showed it.
        var sources: [Source]?
        var tier: String?
    }

    @Published private(set) var items: [Item] = []
    private static let keep = 1000

    private init() {
        if let data = try? Data(contentsOf: Self.file) {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            items = (try? decoder.decode([Item].self, from: data)) ?? []
        }
    }

    func add(_ turn: NotchModel.Turn) {
        // A test run (snapshots, the benchmark) asks real questions, but they aren't yours: they stay out of Chats.
        guard !turn.asked.isEmpty, ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil else { return }
        items.append(Item(asked: turn.asked, reply: turn.reply, date: Date(), steps: turn.steps, spoken: turn.spoken, looked: turn.looked,
                          onLock: turn.onLock, failed: turn.failed, ms: turn.ms, cards: turn.cards.isEmpty ? nil : turn.cards,
                          sources: turn.sources.isEmpty ? nil : turn.sources, tier: turn.tier))
        if items.count > Self.keep { items.removeFirst(items.count - Self.keep) }
        save()
    }

    func remove(_ id: UUID) { items.removeAll { $0.id == id }; save() }
    func clear() { items = []; save() }

    /// Grouped by day, newest day first, oldest first within a day (like a chat).
    func days(matching query: String) -> [(day: Date, items: [Item])] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let found = q.isEmpty ? items : items.filter { $0.asked.localizedCaseInsensitiveContains(q) || $0.reply.localizedCaseInsensitiveContains(q) }
        let groups = Dictionary(grouping: found) { Calendar.current.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!.sorted { $0.date < $1.date }) }
    }

    private func save() {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }
}
