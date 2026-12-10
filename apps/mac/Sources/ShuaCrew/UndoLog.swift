import AppKit

/// Undo Shua: what Shua changed, newest first, each with how to put it back. "Undo that" reverses the latest one.
/// Kept in memory for the last 30 minutes; file backups live in ~/.shuacrew/undo (0700) and are pruned after a day.
@MainActor
final class UndoLog {
    static let shared = UndoLog()

    enum Change {
        case volume(previous: Int)
        case openedApp(bundle: String, name: String)
        case darkMode(previous: Bool)
        /// Text typed into an app: undone with ⌘Z in that app.
        case typed(bundle: String, name: String)
        /// A file Shua wrote or edited: `backup` is the copy from before, nil if the file didn't exist.
        case file(path: String, backup: String?)
    }

    private var changes: [(at: Date, change: Change, what: String)] = []
    static let folder = NSHomeDirectory() + "/.shuacrew/undo"

    func record(_ change: Change, _ what: String) {
        changes.append((Date(), change, what))
        changes.removeAll { Date().timeIntervalSince($0.at) > 1800 }
        if changes.count > 50 { changes.removeFirst(changes.count - 50) }
    }

    var last: String? { changes.last?.what }

    /// Reverses the newest change; says what it did (or why it couldn't).
    func undo() async -> String {
        changes.removeAll { Date().timeIntervalSince($0.at) > 1800 }
        guard let entry = changes.popLast() else { return "There's nothing of mine to undo from the last half hour." }
        switch entry.change {
        case .volume(let previous):
            let r = await Task.detached { SparkHands.volume(level: previous, delta: 0) }.value
            return r.ok ? "Volume back to \(previous)%." : "Couldn't put the volume back."
        case .openedApp(let bundle, let name):
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return "\(name) is already closed." }
            app.terminate()
            return "Closed \(name)."
        case .darkMode(let previous):
            let r = SparkHands.system(["what": "dark_mode", "on": previous])
            return r.ok ? (previous ? "Back to dark mode." : "Back to light mode.") : "Couldn't switch the appearance back."
        case .typed(let bundle, let name):
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return "\(name) isn't open any more." }
            app.activate()
            try? await Task.sleep(for: .milliseconds(250))
            _ = SparkHands.act(["type": "key", "keys": "cmd+z"], screen: NSScreen.main ?? NSScreen.screens[0])
            return "Undid the typing in \(name)."
        case .file(let path, let backup):
            let fm = FileManager.default
            let name = (path as NSString).lastPathComponent
            if let backup {
                do {
                    if fm.fileExists(atPath: path) { try fm.removeItem(atPath: path) }
                    try fm.copyItem(atPath: backup, toPath: path)
                    return "Put \(name) back the way it was."
                } catch { return "Couldn't restore \(name): \(error.localizedDescription)" }
            }
            // It was new: move it to the Trash rather than deleting it outright.
            guard fm.fileExists(atPath: path) else { return "\(name) is already gone." }
            do { try fm.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil); return "Moved the new \(name) to the Trash." }
            catch { return "Couldn't remove \(name): \(error.localizedDescription)" }
        }
    }

    static func currentVolume() -> Int? {
        var err: NSDictionary?
        let r = NSAppleScript(source: "output volume of (get volume settings)")?.executeAndReturnError(&err)
        return r.map { Int($0.int32Value) }
    }

    static var darkModeOn: Bool { UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }

    /// Old backups go after a day.
    static func prune() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(atPath: folder) else { return }
        for item in items {
            let path = folder + "/" + item
            if let date = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date, Date().timeIntervalSince(date) > 86_400 {
                try? fm.removeItem(atPath: path)
            }
        }
    }
}
