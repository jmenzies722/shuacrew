import Foundation

/// Fades the music down while you talk to Shua and while it answers, then back up: the player's own volume (Music or
/// Spotify), so Shua's voice stays at full volume. Runs off the main thread; Apple Events to the player only.
final class Ducker: @unchecked Sendable {
    static var enabled: Bool { UserDefaults.standard.object(forKey: "shua.duckMusic") as? Bool ?? true }

    private let queue = DispatchQueue(label: "shua.ducker")
    private var saved: (app: String, volume: Int)?
    private var generation = 0

    /// Fade the player down (once per exchange).
    func duck(_ app: String) {
        guard Self.enabled, app == "Music" || app == "Spotify" else { return }
        queue.async { [self] in
            generation += 1
            let gen = generation
            if saved == nil {
                guard let now = volume(app), now > 0 else { return }
                saved = (app, now)
            }
            guard let s = saved else { return }
            fade(app, from: volume(app) ?? s.volume, to: max(4, s.volume / 5), gen: gen)
        }
    }

    /// Fade back to where it was.
    func restore() {
        queue.async { [self] in
            generation += 1
            let gen = generation
            guard let s = saved else { return }
            fade(s.app, from: volume(s.app) ?? s.volume, to: s.volume, gen: gen, duration: 0.9)
            if gen == generation { saved = nil }
        }
    }

    private func fade(_ app: String, from: Int, to: Int, gen: Int, duration: Double = 0.45) {
        let steps = 9
        for i in 1...steps {
            guard gen == generation else { return } // a newer duck/restore took over
            let v = from + (to - from) * i / steps
            set(app, v)
            Thread.sleep(forTimeInterval: duration / Double(steps))
        }
    }

    private func volume(_ app: String) -> Int? {
        run("if application \"\(app)\" is running then tell application \"\(app)\" to get sound volume").flatMap { Int($0) }
    }

    private func set(_ app: String, _ v: Int) {
        _ = run("if application \"\(app)\" is running then tell application \"\(app)\" to set sound volume to \(max(0, min(100, v)))")
    }

    private func run(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? result?.stringValue : nil
    }
}
