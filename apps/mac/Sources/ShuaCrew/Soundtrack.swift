import AppKit
import ShuaCrewCore

/// Soundtrack my work: music picked from what you're doing (deep work, admin, creative, late night). Nothing plays
/// until you ask for it; once a soundtrack is on, it follows a lasting change in your work and pauses for meetings.
@MainActor
final class Soundtrack {
    static let shared = Soundtrack()
    private var recent: [WorkKind] = []
    private var timer: Timer?
    /// The kind Shua started music for; nil when no soundtrack is on.
    private(set) var on: WorkKind?
    private var pausedForMeeting = false
    var isLocked: () -> Bool = { false }

    func start() {
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in Task { @MainActor in await self?.sample() } }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private var front: String? {
        guard let f = NSWorkspace.shared.frontmostApplication, f.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        return f.localizedName
    }

    /// What you're doing right now (the last few minutes if there are samples, else the front app).
    var kind: WorkKind {
        let now = WorkKind.pick(app: front ?? "", hour: Calendar.current.component(.hour, from: Date()))
        let settled = WorkKind.settled(recent)
        return recent.count >= 4 && settled != .other ? settled : now
    }

    private func sample() async {
        guard !isLocked(), let app = front else { return }
        recent.append(WorkKind.pick(app: app, hour: Calendar.current.component(.hour, from: Date())))
        if recent.count > 8 { recent.removeFirst(recent.count - 8) }
        guard Prefs.shared.soundtrack, let playing = on, recent.count >= 4 else { return }
        let settled = WorkKind.settled(recent)
        if settled == .meeting {
            if !pausedForMeeting { pausedForMeeting = true; _ = await media(["command": "pause"]); Log.line("soundtrack: paused for a meeting") }
            return
        }
        if pausedForMeeting { pausedForMeeting = false; _ = await media(["command": "play"]); Log.line("soundtrack: back after the meeting"); return }
        // You stopped the music yourself: the soundtrack is over until you ask again.
        if let now = await Task.detached(operation: { SparkHands.nowPlaying() }).value, now["playing"] as? Bool == false { on = nil; return }
        guard settled != .other, settled != playing else { return }
        _ = await play(settled)
    }

    private func media(_ m: [String: Any]) async -> (ok: Bool, message: String) {
        nonisolated(unsafe) let args = m
        return await Task.detached { SparkHands.media(args) }.value
    }

    /// Your own playlist for this kind of work if you named one (shua.soundtrack.<kind>), else a search.
    static func query(_ kind: WorkKind) -> String {
        let own = UserDefaults.standard.string(forKey: "shua.soundtrack.\(kind.rawValue)")?.trimmingCharacters(in: .whitespaces) ?? ""
        return own.isEmpty ? kind.search : own
    }

    private func play(_ kind: WorkKind) async -> (ok: Bool, message: String) {
        let r = await media(["command": "play_query", "query": Self.query(kind)])
        if r.ok { on = kind; pausedForMeeting = false }
        Log.line("soundtrack: \(kind.rawValue) → \(r.ok ? "playing" : "failed")")
        return r
    }

    func perform(_ a: [String: Any]) async -> [String: Any] {
        switch a["op"] as? String ?? "status" {
        case "start":
            let k = (a["kind"] as? String).flatMap(WorkKind.init(rawValue:)) ?? kind
            let chosen = k == .meeting || k == .other ? WorkKind.deep : k
            if let name = a["playlist"] as? String, !name.trimmingCharacters(in: .whitespaces).isEmpty { UserDefaults.standard.set(name, forKey: "shua.soundtrack.\(chosen.rawValue)") }
            let r = await play(chosen)
            return ["ok": r.ok, "message": r.ok ? "Playing \(chosen.title.lowercased()) music (\(Self.query(chosen))). It follows what they're doing and pauses for meetings until they stop it." : r.message]
        case "stop":
            on = nil; pausedForMeeting = false
            let r = await media(["command": "pause"])
            return ["ok": r.ok, "message": r.ok ? "Soundtrack off." : r.message]
        default:
            return ["ok": true, "message": "They're doing \(kind.title.lowercased()) work. Soundtrack: \(on.map { "on (\($0.title.lowercased()))" } ?? "off")."]
        }
    }
}
