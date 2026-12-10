import CoreAudio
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
            // Music on a HomePod, AirPlay or Bluetooth speaker is left alone: Shua talks from the Mac, so fading the
            // room's speaker only fights you (and AirPlay volume changes lag and jump).
            if saved == nil, AudioOutputs.current()?.isRemoteSpeaker == true || (app == "Music" && RemoteSpeakers.musicIsRemote()) { return }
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

/// Speakers Music is streaming to (HomePod, AirPlay, Bluetooth via AirPlay), as opposed to this Mac's own output.
/// Shua's voice always comes out of the Mac, so music on a remote speaker isn't fading for Shua's sake, and "turn it up"
/// should reach the speaker that's actually playing. Never launches Music.
enum RemoteSpeakers {
    /// Music is playing to at least one speaker other than this Mac.
    static func musicIsRemote() -> Bool {
        run("""
        if application "Music" is not running then return "no"
        tell application "Music"
          if player state is not playing then return "no"
          repeat with d in (every AirPlay device whose selected is true)
            if kind of d is not computer then return "yes"
          end repeat
        end tell
        return "no"
        """) == "yes"
    }

    /// Set (level 0–100) or step (delta) the volume of every remote speaker Music is playing to.
    /// Returns the speakers' names and new levels, or nil when Music isn't playing to one.
    static func change(level: Int? = nil, delta: Int = 0) -> String? {
        let target = level.map { "\(max(0, min(100, $0)))" } ?? "((sound volume of d) + (\(delta)))"
        let result = run("""
        if application "Music" is not running then return ""
        tell application "Music"
          set out to ""
          repeat with d in (every AirPlay device whose selected is true)
            if kind of d is not computer then
              set v to \(target)
              if v > 100 then set v to 100
              if v < 0 then set v to 0
              set sound volume of d to v
              set out to out & (name of d) & " " & v & "%, "
            end if
          end repeat
          return out
        end tell
        """)
        guard let r = result, !r.isEmpty else { return nil }
        return String(r.dropLast(2))
    }

    private static func run(_ body: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: "with timeout of 3 seconds\n\(body)\nend timeout")?.executeAndReturnError(&error)
        return error == nil ? result?.stringValue : nil
    }
}

extension AudioOutputs.Device {
    /// A speaker in the room (AirPlay, Bluetooth speaker), not headphones and not the Mac itself.
    var isRemoteSpeaker: Bool {
        let headphones = ["airpods", "headphone", "beats", "buds"].contains { name.lowercased().contains($0) }
        return !headphones && [kAudioDeviceTransportTypeAirPlay, kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport)
    }
}
