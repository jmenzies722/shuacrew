import AppKit
import ShuaCrewCore

/// Shua runs the real Dock: apps in and out, order, size, hiding, position, folders, and saved profiles ("coding
/// mode"). Every change backs the Dock up first so "undo that" puts it back; the Dock restarts for a second to apply.
@MainActor
enum DockControl {
    static let profilesFile = NSHomeDirectory() + "/.shuacrew/dock-profiles.json"

    static func read() -> DockLayout? {
        let tmp = NSTemporaryDirectory() + "shua-dock-\(UUID().uuidString).plist"
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        guard run("/usr/bin/defaults", ["export", "com.apple.dock", tmp]),
              let data = FileManager.default.contents(atPath: tmp),
              let d = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return DockLayout(d)
    }

    /// Writes the Dock and restarts it; the old one is saved for Undo first.
    static func write(_ d: DockLayout, _ what: String) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: UndoLog.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let backup = UndoLog.folder + "/dock-\(Int(Date().timeIntervalSince1970 * 1000)).plist"
        guard run("/usr/bin/defaults", ["export", "com.apple.dock", backup]) else { return false }
        guard apply(d.domain) else { return false }
        UndoLog.shared.record(.dock(backup: backup), what)
        // Keep what was written, so the caller can check the Dock really shows it before saying so.
        let written = UndoLog.folder + "/dock-written.plist"
        if let data = try? PropertyListSerialization.data(fromPropertyList: d.domain, format: .binary, options: 0) {
            FileManager.default.createFile(atPath: written, contents: data); pendingCheck = written
        }
        return true
    }

    /// Imports a whole Dock domain and restarts the Dock.
    static func apply(_ domain: [String: Any]) -> Bool {
        let tmp = NSTemporaryDirectory() + "shua-dock-\(UUID().uuidString).plist"
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: domain, format: .binary, options: 0),
              FileManager.default.createFile(atPath: tmp, contents: data) else { return false }
        return restore(tmp)
    }

    static func restore(_ file: String) -> Bool {
        guard run("/usr/bin/defaults", ["import", "com.apple.dock", file]) else { return false }
        _ = run("/usr/bin/killall", ["Dock"])
        return true
    }

    /// The Dock Shua just wrote, not yet checked.
    private static var pendingCheck: String?

    /// After a change: wait for the Dock to restart and confirm it shows what was written; if it put its old state
    /// back, write it again. False means the change didn't take, and Shua must say so.
    static func confirmLastWrite() async -> Bool {
        guard let file = pendingCheck else { return true }
        pendingCheck = nil
        guard let data = FileManager.default.contents(atPath: file),
              let domain = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return true }
        try? await Task.sleep(for: .milliseconds(1500))
        if read()?.apps.map(\.path) == DockLayout(domain).apps.map(\.path) { return true }
        Log.line("dock: change didn't stick, writing it again")
        return await restoreChecked(file)
    }

    /// Restores a saved Dock and checks it took: a Dock that was itself just restarting can write its old state back
    /// over the import, so this re-reads the Dock and tries again (up to three times) before saying it worked.
    static func restoreChecked(_ file: String) async -> Bool {
        guard let data = FileManager.default.contents(atPath: file),
              let domain = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
        let want = DockLayout(domain).apps.map(\.path)
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(1200)) } // let the restarted Dock settle first
            guard restore(file) else { return false }
            try? await Task.sleep(for: .milliseconds(1500))
            if read()?.apps.map(\.path) == want { return true }
            Log.line("dock: restore didn't stick (try \(attempt + 1))")
        }
        return false
    }

    // MARK: what Shua asks for

    static func perform(_ a: [String: Any]) -> (ok: Bool, message: String) {
        guard var d = read() else { return (false, "Couldn't read the Dock's settings.") }
        let op = (a["op"] as? String ?? "show").lowercased()
        let name = (a["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let position = (a["position"] as? Double).map { Int($0) - 1 }
        switch op {
        case "show":
            return (true, d.summary + profileLine)
        case "add":
            if let folder = a["folder"] as? String {
                let path = (folder as NSString).expandingTildeInPath
                var dir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue else { return (false, "There's no folder at \(folder).") }
                guard d.add(path: path, folder: true) else { return (true, "\((path as NSString).lastPathComponent) is already in the Dock.") }
                return done(d, "added the \((path as NSString).lastPathComponent) folder to the Dock")
            }
            guard let app = QuickRunner.installedApp(named: name) else { return (false, "Couldn't find an app called \(name).") }
            guard d.add(path: app.url.path, at: position) else { return (true, "\(app.name) is already in the Dock.") }
            return done(d, "added \(app.name) to the Dock")
        case "remove":
            guard let gone = d.remove(name) else { return (false, "\(name) isn't in the Dock.") }
            return done(d, "took \(gone.label) out of the Dock")
        case "move":
            guard let position, d.move(name, to: position) else { return (false, "\(name) isn't in the Dock.") }
            return done(d, "moved \(name) in the Dock")
        case "set":
            var what: [String] = []
            if let v = a["size"] as? Double { d.size = Int(v); what.append("size \(d.size)") }
            if let v = a["autohide"] as? Bool { d.autohide = v; what.append(v ? "hiding" : "always shown") }
            if let v = a["magnification"] as? Bool { d.magnification = v; what.append("magnification \(v ? "on" : "off")") }
            if let v = a["magnified_size"] as? Double { d.largeSize = Int(v); d.magnification = true; what.append("magnified size \(d.largeSize)") }
            if let v = a["recents"] as? Bool { d.showRecents = v; what.append("recent apps \(v ? "shown" : "hidden")") }
            if let v = a["side"] as? String { d.position = v.lowercased(); what.append("on the \(d.position)") }
            guard !what.isEmpty else { return (false, "Nothing to change.") }
            return done(d, "set the Dock: \(what.joined(separator: ", "))")
        case "unused":
            let days = (a["days"] as? Double).map { Int($0) } ?? 30
            let stale = d.apps.filter { t in
                guard let used = lastUsed(t.path) else { return false }
                return Date().timeIntervalSince(used) > Double(days) * 86400
            }
            return (true, stale.isEmpty ? "Everything in the Dock was used in the last \(days) days." : "Not opened in \(days)+ days: \(stale.map(\.label).joined(separator: ", ")).")
        case "save_profile":
            guard !name.isEmpty else { return (false, "Give the profile a name.") }
            var all = profiles().filter { $0.name.lowercased() != name.lowercased() }
            all.append(DockProfile(name: name, from: d))
            save(all)
            return (true, "Saved this Dock as “\(name)”.")
        case "apply_profile":
            guard let p = profiles().first(where: { $0.name.lowercased() == name.lowercased() }) ?? profiles().first(where: { $0.name.lowercased().hasPrefix(name.lowercased()) }) else {
                return (false, "No Dock profile called \(name). Saved: \(profiles().map(\.name).joined(separator: ", ")).")
            }
            p.apply(to: &d)
            return done(d, "switched the Dock to \(p.name)")
        case "delete_profile":
            let all = profiles()
            guard all.contains(where: { $0.name.lowercased() == name.lowercased() }) else { return (false, "No Dock profile called \(name).") }
            save(all.filter { $0.name.lowercased() != name.lowercased() })
            return (true, "Deleted the “\(name)” Dock profile.")
        case "build_profile":
            // A new profile from a list of app names (and folders), without touching the Dock now.
            guard !name.isEmpty else { return (false, "Give the profile a name.") }
            let names = a["apps"] as? [String] ?? []
            let found = names.compactMap { QuickRunner.installedApp(named: $0) }
            let missing = names.filter { n in QuickRunner.installedApp(named: n) == nil }
            var p = DockProfile(name: name, from: d)
            p.apps = found.map(\.url.path)
            if let folders = a["folders"] as? [String] { p.folders = folders.map { ($0 as NSString).expandingTildeInPath } }
            if let v = a["size"] as? Double { p.size = Int(v) }
            if let v = a["autohide"] as? Bool { p.autohide = v }
            var all = profiles().filter { $0.name.lowercased() != name.lowercased() }
            all.append(p)
            save(all)
            return (true, "Saved “\(name)” with \(found.map(\.name).joined(separator: ", "))." + (missing.isEmpty ? "" : " Couldn't find: \(missing.joined(separator: ", ")).") + " Say “switch to \(name)” to use it.")
        default:
            return (false, "Unknown Dock change: \(op).")
        }
    }

    private static func done(_ d: DockLayout, _ what: String) -> (ok: Bool, message: String) {
        write(d, what) ? (true, what.prefix(1).uppercased() + what.dropFirst() + ".") : (false, "Couldn't change the Dock.")
    }

    private static var profileLine: String {
        let p = profiles()
        return p.isEmpty ? "" : "\nSaved profiles: \(p.map(\.name).joined(separator: ", "))."
    }

    static func profiles() -> [DockProfile] {
        guard let data = FileManager.default.contents(atPath: profilesFile) else { return [] }
        return (try? JSONDecoder().decode([DockProfile].self, from: data)) ?? []
    }

    static func save(_ all: [DockProfile]) {
        guard let data = try? JSONEncoder().encode(all) else { return }
        FileManager.default.createFile(atPath: profilesFile, contents: data, attributes: [.posixPermissions: 0o600])
    }

    static func lastUsed(_ path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit(); return p.terminationStatus == 0 } catch { return false }
    }
}
