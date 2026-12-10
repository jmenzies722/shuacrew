import AppKit
import SwiftUI

/// Focus-aware Shua: when a Focus turns on (Work, Sleep, Do Not Disturb, Gaming…), the notch's glow takes the Focus's
/// colour, Shua's nudges go quiet (shown, never spoken or popped open), and if you've saved a Dock profile with the
/// Focus's name, the Dock switches to it (and back to a "Default" profile when the Focus ends, if there is one).
///
/// macOS has no public "which Focus is on" API, so this reads the Focus database the system keeps in
/// ~/Library/DoNotDisturb/DB (readable with the Full Disk Access Shua already has for texts), checking every few
/// seconds and only re-reading when the file changes. A Shortcuts Focus automation can also say it directly:
/// shuacrew://focus?name=Work (and shuacrew://focus?off).
@MainActor
final class FocusWatch: ObservableObject {
    static let shared = FocusWatch()
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "shua.focusAware") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "shua.focusAware"); shared.check(force: true) }
    }

    struct Mode: Equatable { var id: String; var name: String; var symbol: String; var tint: Color }
    @Published private(set) var active: Mode?
    /// Told when the Focus changes (old, new).
    var onChange: ((Mode?, Mode?) -> Void)?

    private static let db = NSHomeDirectory() + "/Library/DoNotDisturb/DB"
    private var stamp: Date?
    private var timer: Timer?
    /// Set by a shuacrew://focus link: wins over the file until the next change there.
    private var told: Mode?

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in Task { @MainActor in self?.check() } }
        check(force: true)
    }

    /// The tint the notch uses while a Focus is on.
    var tint: Color? { Self.enabled ? active?.tint : nil }

    /// From a shuacrew://focus link: a Focus by name, or nil for off.
    func set(name: String?) {
        guard let name, !name.isEmpty else { told = nil; apply(nil); return }
        let known = Self.modes().values.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        told = known ?? Mode(id: "link." + name.lowercased(), name: name, symbol: "moon.fill", tint: Color(nsColor: .systemIndigo))
        apply(told)
    }

    func check(force: Bool = false) {
        guard Self.enabled else { apply(nil); return }
        let path = Self.db + "/Assertions.json"
        let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        guard force || modified != stamp else { return }
        stamp = modified
        guard let data = FileManager.default.contents(atPath: path) else { apply(told); return }
        apply(Self.current(from: data) ?? told)
    }

    private func apply(_ mode: Mode?) {
        guard mode != active else { return }
        let old = active
        withAnimation(.easeInOut(duration: 0.6)) { active = mode }
        Log.line("focus: \(old?.name ?? "none") → \(mode?.name ?? "none")")
        onChange?(old, mode)
    }

    /// The newest assertion still in force names the Focus that's on.
    static func current(from data: Data) -> Mode? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let blocks = json["data"] as? [[String: Any]] else { return nil }
        let now = Date().timeIntervalSinceReferenceDate
        var best: (start: Double, id: String)?
        for block in blocks {
            for record in block["storeAssertionRecords"] as? [[String: Any]] ?? [] {
                guard let details = record["assertionDetails"] as? [String: Any], let id = details["assertionDetailsModeIdentifier"] as? String else { continue }
                if let end = details["assertionDetailsUserVisibleEndDate"] as? Double, end < now { continue }
                let start = record["assertionStartDateTimestamp"] as? Double ?? 0
                if best == nil || start > best!.start { best = (start, id) }
            }
        }
        guard let id = best?.id else { return nil }
        return modes()[id] ?? Mode(id: id, name: "Focus", symbol: "moon.fill", tint: Color(nsColor: .systemIndigo))
    }

    /// Every Focus set up on this Mac: its name, symbol and colour.
    static func modes() -> [String: Mode] {
        guard let data = FileManager.default.contents(atPath: db + "/ModeConfigurations.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blocks = json["data"] as? [[String: Any]] else { return [:] }
        var out: [String: Mode] = [:]
        for block in blocks {
            for (id, value) in block["modeConfigurations"] as? [String: Any] ?? [:] {
                guard let mode = (value as? [String: Any])?["mode"] as? [String: Any] else { continue }
                out[id] = Mode(id: id, name: mode["name"] as? String ?? "Focus", symbol: mode["symbolImageName"] as? String ?? "moon.fill",
                               tint: color(mode["tintColorName"] as? String))
            }
        }
        return out
    }

    private static func color(_ name: String?) -> Color {
        let ns: NSColor = switch name ?? "" {
        case "systemBlueColor": .systemBlue
        case "systemTealColor": .systemTeal
        case "systemGreenColor": .systemGreen
        case "systemMintColor": .systemMint
        case "systemOrangeColor": .systemOrange
        case "systemPinkColor": .systemPink
        case "systemPurpleColor": .systemPurple
        case "systemRedColor": .systemRed
        case "systemYellowColor": .systemYellow
        case "systemCyanColor": .systemCyan
        case "systemBrownColor": .systemBrown
        case "systemGrayColor": .systemGray
        default: .systemIndigo
        }
        // Lifted a little so it reads on black glass, like the accents.
        return Color(nsColor: ns.blended(withFraction: 0.2, of: .white) ?? ns)
    }
}
