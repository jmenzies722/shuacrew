import AppKit
import SwiftUI

/// Every setting ShuaCrew has, in one place: the Settings window edits these, the notch and the lock card read them.
/// Each is stored in UserDefaults under `shua.<name>`, so a change is saved the moment it's made.
@MainActor
final class Prefs: ObservableObject {
    static let shared = Prefs()

    enum Accent: String, CaseIterable, Identifiable {
        case blue, violet, mint, sunset, rose, mono
        var id: String { rawValue }
        var name: String { rawValue == "mono" ? "Graphite" : rawValue.capitalized }
        /// (light, deep): the accent and its deeper partner for gradients.
        var colors: (Color, Color) {
            switch self {
            case .blue: (Color(red: 0.40, green: 0.70, blue: 1.0), Color(red: 0.25, green: 0.36, blue: 1.0))
            case .violet: (Color(red: 0.70, green: 0.56, blue: 1.0), Color(red: 0.45, green: 0.28, blue: 0.98))
            case .mint: (Color(red: 0.42, green: 0.95, blue: 0.80), Color(red: 0.10, green: 0.70, blue: 0.62))
            case .sunset: (Color(red: 1.0, green: 0.72, blue: 0.32), Color(red: 1.0, green: 0.42, blue: 0.20))
            case .rose: (Color(red: 1.0, green: 0.55, blue: 0.68), Color(red: 0.92, green: 0.25, blue: 0.48))
            case .mono: (Color(white: 0.92), Color(white: 0.62))
            }
        }
    }

    enum CardStyle: String, CaseIterable, Identifiable {
        case glass, frosted, clear, midnight
        var id: String { rawValue }
        var name: String { rawValue.capitalized }
        var note: String {
            switch self {
            case .glass: "Smoked glass, tinted by the cover"
            case .frosted: "Bright, heavy frost"
            case .clear: "Barely there"
            case .midnight: "Solid black"
            }
        }
    }

    enum LockSpot: String, CaseIterable, Identifiable {
        case upper, middle, lower
        var id: String { rawValue }
        var name: String { rawValue.capitalized }
        /// Where the card's top sits, as a fraction of the screen height from the bottom.
        var top: CGFloat { switch self { case .upper: 0.72; case .middle: 0.62; case .lower: 0.48 } }
    }

    enum Brain: String, CaseIterable, Identifiable {
        case opus = "claude-opus-5-5", sonnet = "claude-sonnet-5-5", haiku = "claude-haiku-5-5"
        var id: String { rawValue }
        var name: String { switch self { case .opus: "Opus 5.5"; case .sonnet: "Sonnet 5.5"; case .haiku: "Haiku 5.5" } }
        var note: String { switch self { case .opus: "Smartest"; case .sonnet: "Balanced"; case .haiku: "Fastest" } }
    }

    // Look
    @Published var accent: Accent { didSet { save("accent", accent.rawValue) } }
    @Published var glowFromArtwork: Bool { didSet { save("glowFromArtwork", glowFromArtwork) } }
    @Published var duckMusic: Bool { didSet { save("duckMusic", duckMusic) } }
    // Notch
    @Published var hoverToPeek: Bool { didSet { save("hoverToPeek", hoverToPeek) } }
    @Published var hoverDelay: Double { didSet { save("hoverDelay", hoverDelay) } }
    @Published var haptics: Bool { didSet { save("haptics", haptics) } }
    @Published var musicEars: Bool { didSet { save("musicEars", musicEars) } }
    @Published var holdToTalk: Bool { didSet { save("holdToTalk", holdToTalk) } }
    @Published var autoCollapse: Bool { didSet { save("autoCollapse", autoCollapse) } }
    // Shua
    @Published var brain: Brain { didSet { save("model", brain.rawValue); onBrainChange() } }
    @Published var speechRate: Double { didSet { save("speechRate", speechRate) } }
    // Lock screen
    @Published var lockCard: Bool { didSet { save("lockCard", lockCard) } }
    @Published var lockStyle: CardStyle { didSet { save("lockStyle", lockStyle.rawValue) } }
    @Published var lockSpot: LockSpot { didSet { save("lockSpot", lockSpot.rawValue) } }
    @Published var lockPlayer: Bool { didSet { save("lockPlayer", lockPlayer) } }
    @Published var lockShua: Bool { didSet { save("lockShua", lockShua) } }
    @Published var lockCalendar: Bool { didSet { save("lockCalendar", lockCalendar) } }
    @Published var lockBattery: Bool { didSet { save("lockBattery", lockBattery) } }
    @Published var lockOutput: Bool { didSet { save("lockOutput", lockOutput) } }
    @Published var lockWiFi: Bool { didSet { save("lockWiFi", lockWiFi) } }
    @Published var soundOnLock: Bool { didSet { save("soundOnLock", soundOnLock) } }
    @Published var soundOnUnlock: Bool { didSet { save("soundOnUnlock", soundOnUnlock) } }

        /// Called when the model changes, so the brain can restart on it.
    var onBrainChange: () -> Void = {}

    private init() {
        let d = UserDefaults.standard
        func bool(_ k: String, _ fallback: Bool) -> Bool { d.object(forKey: "shua.\(k)") as? Bool ?? fallback }
        accent = Accent(rawValue: d.string(forKey: "shua.accent") ?? "") ?? .blue
        glowFromArtwork = bool("glowFromArtwork", true)
        duckMusic = bool("duckMusic", true)
        hoverToPeek = bool("hoverToPeek", true)
        hoverDelay = d.object(forKey: "shua.hoverDelay") as? Double ?? 0.12
        haptics = bool("haptics", true)
        musicEars = bool("musicEars", true)
        holdToTalk = bool("holdToTalk", true)
        autoCollapse = bool("autoCollapse", true)
        brain = Brain(rawValue: d.string(forKey: "shua.model") ?? "") ?? .opus
        speechRate = d.object(forKey: "shua.speechRate") as? Double ?? 1.06
        lockCard = bool("lockCard", true)
        lockStyle = CardStyle(rawValue: d.string(forKey: "shua.lockStyle") ?? "") ?? .glass
        lockSpot = LockSpot(rawValue: d.string(forKey: "shua.lockSpot") ?? "") ?? .middle
        lockPlayer = bool("lockPlayer", true)
        lockShua = bool("lockShua", true)
        lockCalendar = bool("lockCalendar", true)
        lockBattery = bool("lockBattery", true)
        lockOutput = bool("lockOutput", true)
        lockWiFi = bool("lockWiFi", false)
        soundOnLock = bool("soundOnLock", false)
        soundOnUnlock = bool("soundOnUnlock", false)
    }

    private func save(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: "shua.\(key)") }
}

/// The Claude logins Shua can use: the main plan (~/.shuacrew/claude-accounts/2) and, while it's out of usage, a backup
/// login already signed in on this Mac (Claude Code's ~/.claude-bwpro). The work login (~/.claude-nectar) is never used.
enum Accounts {
    struct Login { let dir: String; let email: String }
    static var useBackup: Bool {
        get { UserDefaults.standard.object(forKey: "shua.useBackupAccount") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "shua.useBackupAccount") }
    }
    static var main: Login? { login(NSHomeDirectory() + "/.shuacrew/claude-accounts/2") }
    static var backup: Login? { login(NSHomeDirectory() + "/.claude-bwpro") }
    private static func login(_ dir: String) -> Login? {
        guard let data = FileManager.default.contents(atPath: dir + "/.claude.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = json["oauthAccount"] as? [String: Any], let email = account["emailAddress"] as? String else { return nil }
        return Login(dir: dir, email: email)
    }
}
