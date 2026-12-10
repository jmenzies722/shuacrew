import AppKit
import Foundation

/// What Shua has learned about you (~/.shuacrew/memory.md, 0600): written by the brain as it learns, shown and pruned
/// in Settings. One fact per line.
@MainActor
final class MemoryStore: ObservableObject {
    static let shared = MemoryStore()
    static let file = NSHomeDirectory() + "/.shuacrew/memory.md"
    @Published private(set) var facts: [String] = []

    private init() {
        reload()
        // Refresh when the brain adds something while Settings is open.
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in Task { @MainActor in self?.reload() } }
    }

    func reload() {
        let text = (try? String(contentsOfFile: Self.file, encoding: .utf8)) ?? ""
        let now = Self.parse(text)
        if now != facts { facts = now }
    }

    nonisolated static func parse(_ text: String) -> [String] {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0 }
    }

    func forget(_ fact: String) { save(facts.filter { $0 != fact }) }
    func forgetAll() { save([]) }

    private func save(_ list: [String]) {
        let text = "# What Shua knows about you\n\n" + list.map { "- \($0)" }.joined(separator: "\n") + "\n"
        FileManager.default.createFile(atPath: Self.file, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
        facts = list
    }
}

/// NetShua, the owner's agentic browser: Shua drives it through NetShua's agent bridge once that's switched on.
enum NetShuaLink {
    static let token = NSHomeDirectory() + "/Library/Application Support/NetShua/agent-token"
    static var ready: Bool { FileManager.default.fileExists(atPath: token) }
    static func open() {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.netshua.NetShua") ?? URL(fileURLWithPath: "/Applications/NetShua.app")
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }
}
