import AppKit
import ShuaCrewCore

/// Shua's sound design: one soft, distinct cue per moment (listening, heard you, done, something went wrong, Shua has
/// something for you, put away), each paired with the matching trackpad tap so sound and touch say the same thing.
/// The tones are synthesised (EarconSynth) and placed up at the notch; the instrument is Settings → Shua → Sounds.
@MainActor
enum Sounds {
    enum Cue { case listen, heard, done, error, arrive, away }

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "shua.sounds") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "shua.sounds") }
    }

    static func play(_ cue: Cue) {
        if Prefs.shared.haptics, let tap = haptic(cue) { NSHapticFeedbackManager.defaultPerformer.perform(tap, performanceTime: .now) }
        guard enabled else { return }
        let (kind, volume): (EarconSynth.Kind, Float) = switch cue {
        case .listen: (.listen, 0.6)
        case .heard: (.sent, 0.5)
        case .done: (.done, 0.45)
        case .error: (.error, 0.5)
        case .arrive: (.done, 0.6)
        case .away: (.off, 0.35)
        }
        SparkSounds.shared.play(kind, volume: volume)
    }

    /// Get the audio engine running before a cue is needed (the hotkey went down), so it plays without a lag.
    static func warm() { if enabled { SparkSounds.shared.warm() } }

    private static func haptic(_ cue: Cue) -> NSHapticFeedbackManager.FeedbackPattern? {
        switch cue {
        case .listen, .heard: .alignment
        case .done, .arrive: .levelChange
        case .error: .generic
        case .away: nil
        }
    }
}
