import AppKit
import ShuaCrewCore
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

    /// How the notch itself looks when it opens.
    enum NotchLook: String, CaseIterable, Identifiable {
        case liquid, black, glass, tinted
        var id: String { rawValue }
        var name: String { self == .liquid ? "Liquid Glass" : rawValue.capitalized }
        var note: String {
            switch self {
            case .liquid: "macOS Liquid Glass: bends and lights what's behind it"
            case .black: "Solid, like the notch grew"
            case .glass: "Dark frosted glass"
            case .tinted: "Glass lit by your accent"
            }
        }
    }

    enum NotchSize: String, CaseIterable, Identifiable {
        case standard, roomy
        var id: String { rawValue }
        var name: String { rawValue.capitalized }
        /// Extra width when open, beyond what the header needs.
        var extra: CGFloat { self == .roomy ? 80 : 0 }
    }

    enum Brain: String, CaseIterable, Identifiable {
        /// Auto (owner, 2026-12-15: "auto mode, based on the request"): simple asks on Sonnet, real work on Opus, deep
        /// asks on Opus at high effort. Brain.swift turns it into the brain's routing settings.
        case auto = "auto", opus = "claude-opus-5-5", sonnet = "claude-sonnet-5-5", haiku = "claude-haiku-5-5"
        var id: String { rawValue }
        var name: String { switch self { case .auto: "Auto"; case .opus: "Opus 5.5"; case .sonnet: "Sonnet 5.5"; case .haiku: "Haiku 5.5" } }
        var note: String { switch self { case .auto: "Picks per ask"; case .opus: "Smartest"; case .sonnet: "Balanced"; case .haiku: "Fastest" } }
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
    /// Shua never takes the keyboard for its own openings, never peeks while you type or drag, and tucks away when you carry on working.
    /// Shua's eyes show a mood (sleepy at night, a squint on long jobs, a smile when an answer lands).
    /// A small model reads each risky action against what you asked; its one line shows on the confirm card.
    @Published var secondOpinion: Bool { didSet { save("secondOpinion", secondOpinion); onBrainChange() } }
    /// How Shua gives opinions: calm, balanced or bold.
    @Published var personality: String { didSet { UserDefaults.standard.set(personality, forKey: "shua.personality"); onBrainChange() } }
    /// Left alone, the notch's eyes follow your pointer, wander when bored and doze off.
    @Published var pet: Bool { didSet { save("pet", pet) } }
    /// Once you start a work soundtrack, it follows what you're doing and pauses for meetings.
    @Published var soundtrack: Bool { didSet { save("soundtrack", soundtrack) } }
    /// Streaks and trophies for using Shua, shown on the evening card.
    @Published var trophies: Bool { didSet { save("trophies", trophies) } }
    @Published var moods: Bool { didSet { save("moods", moods) } }
    /// Confetti from the notch when a timer or background task finishes, and Shua nodding to the music.
    @Published var celebrate: Bool { didSet { save("celebrate", celebrate) } }
    @Published var outOfWay: Bool { didSet { save("outOfWay", outOfWay) } }
    /// Spoken asks stay in the notch (the wave only); the chat comes down when you look for it.
    /// The tiles pinned under the peek ("next,weather,focus,today"); "" is none.
    @Published var shelf: String { didSet { save("shelf", shelf) } }
    /// Quick controls (focus, timer, music, voice) on the lock card.
    @Published var lockControls: Bool { didSet { save("lockControls", lockControls) } }
    @Published var minimalVoice: Bool { didSet { save("minimalVoice", minimalVoice) } }
    /// A typing field inside the notch. Off: the notch is for talking, and typing happens in the chat window (⌥Space).
    @Published var notchChat: Bool { didSet { save("notchChat", notchChat) } }
    /// Auto mode: each ask gets the model and effort it deserves (quick, work, deep).
    @Published var autoMode: Bool { didSet { save("auto", autoMode); onBrainChange() } }
    /// The model for deep asks in auto mode ("" = the chat model, thinking harder).
    @Published var deepModel: String { didSet { save("deepModel", deepModel); onBrainChange() } }
    /// Look things up through your other Claude accounts' connectors.
    @Published var otherAccounts: Bool { didSet { save("otherAccounts", otherAccounts); onBrainChange() } }
    @Published var notchLook: NotchLook { didSet { save("notchLook", notchLook.rawValue) } }
    @Published var notchSize: NotchSize { didSet { save("notchSize", notchSize.rawValue) } }
    @Published var notchShadow: Bool { didSet { save("notchShadow", notchShadow) } }
    @Published var notchOutline: Bool { didSet { save("notchOutline", notchOutline) } }
    // Talking
    /// After Shua answers out loud, it listens again on its own, so a conversation flows without the hotkey.
    @Published var autoTalk: Bool { didSet { save("autoTalk", autoTalk) } }
    /// "Hey Shua": the mic listens for the name (on this Mac only).
    @Published var heyShua: Bool { didSet { save("heyShua", heyShua) } }
    /// Talk over Shua to interrupt it.
    @Published var bargeIn: Bool { didSet { save("bargeIn", bargeIn) } }
    /// Allowing something Shua asked about (send, delete, push…) needs Touch ID, or the Mac's password.
    @Published var touchToApprove: Bool { didSet { save("touchToApprove", touchToApprove) } }
    /// Shua saves lasting facts about you as it learns them (~/.shuacrew/memory.md).
    @Published var autoLearn: Bool { didSet { save("autoLearn", autoLearn); onBrainChange() } }
    // Proactive
    @Published var meetingAlerts: Bool { didSet { save("meetingAlerts", meetingAlerts) } }
    /// Minutes before a meeting for the heads-up.
    @Published var meetingLead: Int { didSet { save("meetingLead", meetingLead) } }
    /// An evening card with today's time per app and what's first tomorrow (counted on this Mac only).
    @Published var dayReview: Bool { didSet { save("dayReview", dayReview) } }
    @Published var morningBrief: Bool { didSet { save("morningBrief", morningBrief) } }
    /// On unlock or login, offer one useful thing (resume work, a meeting soon, something due). Twice a day at most.
    @Published var unlockOffer: Bool { didSet { save("unlockOffer", unlockOffer) } }
    /// Opening the lid or waking the Mac shows the time, battery and next meeting for a moment.
    @Published var peekOnWake: Bool { didSet { save("peekOnWake", peekOnWake) } }
    /// Nudges are said out loud, not only shown.
    @Published var speakNudges: Bool { didSet { save("speakNudges", speakNudges) } }
    /// While you're learning with Shua: an evening drill and a Sunday learning report.
    @Published var coachNudges: Bool { didSet { save("coachNudges", coachNudges) } }
    /// Hold the right ⌥ Option key to dictate into whatever text field has focus.
    @Published var dictate: Bool { didSet { save("dictate", dictate) } }
    /// Text yourself in Messages (iPhone, Watch, glasses) and Shua answers there.
    @Published var texts: Bool { didSet { save("texts", texts); onBrainChange() } }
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
        outOfWay = bool("outOfWay", true)
        minimalVoice = bool("minimalVoice", true)
        notchChat = bool("notchChat", false)
        autoMode = bool("auto", true)
        deepModel = UserDefaults.standard.string(forKey: "shua.deepModel") ?? ""
        otherAccounts = bool("otherAccounts", true)
        lockControls = bool("lockControls", true)
        shelf = UserDefaults.standard.string(forKey: "shua.shelf") ?? ShelfTile.save(ShelfTile.standard)
        moods = bool("moods", true)
        secondOpinion = bool("secondOpinion", true)
        personality = UserDefaults.standard.string(forKey: "shua.personality") ?? "balanced"
        pet = bool("pet", true)
        soundtrack = bool("soundtrack", true)
        trophies = bool("trophies", true)
        celebrate = bool("celebrate", true)
        hoverDelay = d.object(forKey: "shua.hoverDelay") as? Double ?? 0.2
        haptics = bool("haptics", true)
        musicEars = bool("musicEars", true)
        holdToTalk = bool("holdToTalk", true)
        autoCollapse = bool("autoCollapse", true)
        // Liquid Glass arrived 2026-12-15 (the owner asked for the real macOS look): moved to it once, choosable after.
        if !d.bool(forKey: "shua.liquidMoved") { d.set(NotchLook.liquid.rawValue, forKey: "shua.notchLook"); d.set(true, forKey: "shua.liquidMoved") }
        notchLook = NotchLook(rawValue: d.string(forKey: "shua.notchLook") ?? "") ?? .liquid
        notchSize = NotchSize(rawValue: d.string(forKey: "shua.notchSize") ?? "") ?? .standard
        notchShadow = bool("notchShadow", true)
        notchOutline = bool("notchOutline", true)
        autoTalk = bool("autoTalk", true)
        heyShua = bool("heyShua", false)
        bargeIn = bool("bargeIn", true)
        touchToApprove = bool("touchToApprove", true)
        autoLearn = bool("autoLearn", true)
        meetingAlerts = bool("meetingAlerts", true)
        meetingLead = d.object(forKey: "shua.meetingLead") as? Int ?? 5
        morningBrief = bool("morningBrief", true)
        dayReview = bool("dayReview", true)
        unlockOffer = bool("unlockOffer", true)
        peekOnWake = bool("peekOnWake", true)
        speakNudges = bool("speakNudges", true)
        coachNudges = bool("coachNudges", true)
        dictate = bool("dictate", true)
        texts = bool("texts", true)
        brain = Brain(rawValue: d.string(forKey: "shua.model") ?? "") ?? .auto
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
/// login already signed in on this Mac (Claude Code's ~/.claude-bwpro), and last of all the Nectar login (~/.claude-nectar).
enum Accounts {
    struct Login { let dir: String; let email: String; var org: String = "" }
    static var useBackup: Bool {
        get { UserDefaults.standard.object(forKey: "shua.useBackupAccount") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "shua.useBackupAccount") }
    }
    static var main: Login? { login(NSHomeDirectory() + "/.shuacrew/claude-accounts/2") }
    static var backup: Login? { backups.first }
    /// Every other personal login, in the order Shua falls back to them: the Brazework plan, then any added under
    /// ~/.shuacrew/claude-accounts (3, 4…), then the Nectar login, used only once every personal plan is out.
    static var backups: [Login] {
        let root = NSHomeDirectory() + "/.shuacrew/claude-accounts"
        let extra = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { $0 != "2" }.sorted().map { root + "/" + $0 }
        var seen = Set<String>()
        let nectar = NSHomeDirectory() + "/.claude-nectar"
        // The same plan signed in twice adds nothing.
        return ([NSHomeDirectory() + "/.claude-bwpro"] + extra + [nectar]).compactMap(login).filter { seen.insert($0.org).inserted }
    }
    private static func login(_ dir: String) -> Login? {
        guard let data = FileManager.default.contents(atPath: dir + "/.claude.json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let account = json["oauthAccount"] as? [String: Any], let email = account["emailAddress"] as? String else { return nil }
        return Login(dir: dir, email: email, org: account["organizationUuid"] as? String ?? account["organizationName"] as? String ?? dir)
    }
}
