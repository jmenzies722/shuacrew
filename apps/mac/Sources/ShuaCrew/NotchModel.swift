import AppKit
import ShuaCrewCore
import SwiftUI

/// Everything the notch shows. The controller changes it; the views only read it and call back.
@MainActor
final class NotchModel: ObservableObject {
    /// listen: you summoned Shua by voice (or are dictating): a small island under the notch with your words, live.
    enum Mode { case rest, peek, listen, open }
    enum Activity: Equatable { case idle, listening, thinking(String), speaking }

    struct Opinion: Equatable { let risk: String; let note: String }
    struct Confirm: Equatable { let id: String; let reason: String; let detail: String; var opinion: Opinion? = nil }
    /// The end-of-job check Shua reported: what it saw, or the step that didn't take.
    struct Check: Equatable { let ok: Bool; let saw: String; let missed: String }
    struct Turn: Identifiable, Equatable {
        let id = UUID()
        var asked: String
        var spoken = false
        var looked = false
        var reply = ""
        var steps: [String] = []
        var step: String?
        var confirm: Confirm?
        var failed: String?
        var done = false
        /// Said while Shua was working: it adjusted that job instead of starting a new one.
        var steered = false
        /// Auto mode's pick: "quick", "work" or "deep" (nil when auto mode is off).
        var tier: String?
        var ms: Int?
        /// Asked from the lock screen (the lock card shows it; Shua could only answer, search, and run music then).
        var onLock = false
        /// Interactive cards Shua drew with this answer.
        var cards: [AnswerCard] = []
        /// What Shua searched for and the pages it read, as it goes (and the links in its answer once it's done).
        var sources: [Source] = []
        /// Where Shua is in a longer task it planned: step n of total (progress tool).
        var progress: (step: Int, total: Int)?
        /// The plan Shua showed before starting (editable until it starts, then a checklist).
        var plan: PlanEdit?
        var planID = ""
        var planTitle = ""
        var planLocked = false
        var check: Check?
        /// A rule Shua took from your "no" this turn.
        var lesson: String?
        static func == (a: Turn, b: Turn) -> Bool {
            a.id == b.id && a.plan == b.plan && a.planLocked == b.planLocked && a.check == b.check && a.lesson == b.lesson && a.asked == b.asked && a.reply == b.reply && a.steps == b.steps && a.step == b.step && a.confirm == b.confirm
                && a.failed == b.failed && a.done == b.done && a.ms == b.ms && a.cards == b.cards && a.sources == b.sources && a.progress?.step == b.progress?.step && a.progress?.total == b.progress?.total
        }
    }
    struct Playing: Equatable {
        var title: String, artist: String, app: String
        var playing: Bool
        var art: NSImage?
        /// The cover's average colour, brightened: tints the bars, the scrubber and the glow behind the card.
        var tint: Color = Color(red: 0.40, green: 0.70, blue: 1.0)
        var position: Double = 0
        var duration: Double = 0
        /// When `position` was read; the elapsed time runs on from here while it plays.
        var stamp = Date()
        func elapsed(at now: Date) -> Double {
            guard duration > 0 else { return 0 }
            return min(duration, position + (playing ? now.timeIntervalSince(stamp) : 0))
        }
        static func == (a: Playing, b: Playing) -> Bool {
            a.title == b.title && a.artist == b.artist && a.playing == b.playing && (a.art == nil) == (b.art == nil) && a.position == b.position
        }
    }

    struct LookLesson: Equatable { var title: String; var detail: String; var symbol: String; var progress: Double = 0; var done = false }

    /// Right ⌥ dictation in progress: where the words will go, and how far along it is.
    struct Dictating: Equatable {
        enum Phase: Equatable { case listening, refining, pasted }
        var app: String
        var icon: NSImage?
        var phase: Phase = .listening
        static func == (a: Dictating, b: Dictating) -> Bool { a.app == b.app && a.phase == b.phase }
    }
    @Published var dictating: Dictating?
    /// Push-to-talk keys are down (letting go sends).
    @Published var holdingKeys = false
    /// When the current listening began (the clock beside the camera).
    @Published var listenStarted: Date?
    /// The Mac just woke or unlocked: a few seconds of the time, battery and what's next.
    @Published var wakeGlance = false
    /// The one thing Shua offers when you unlock; shown under the wake glance, gone when dismissed or acted on.
    @Published var offer: UnlockOffer?
    var takeOffer: (UnlockOffer) -> Void = { _ in }
    var dismissOffer: () -> Void = {}
    /// The morning brief, slid down from the notch as a sheet (weather, first meeting, email, today's focus).
    @Published var brief: AnswerCard?
    var dismissBrief: () -> Void = {}
    /// The clipboard history is showing in the open notch.
    @Published var showClips = false
    /// The screen grab now attached (its chips show instead of the file actions).
    @Published var grab: URL?
    var startGrab: () -> Void = {}
    /// A swipe on the notch just skipped: which way (the ear shows it for a moment).
    @Published var swiped: String?

    @Published var mode: Mode = .rest
    /// How Shua's eyes feel: sleepy late at night, squinting through a long job, a smile when an answer lands.
    @Published var mood: Mood = .calm
    /// Confetti: when the current burst began (nil when there's none), and which burst it is.
    @Published var confetti: Date?
    var confettiSeed = 0
    /// Where Shua's hands are on the screen (-1 left … 1 right, 0 none): the eyes glance that way.
    @Published var lookX: CGFloat = 0
    /// You carried on typing while an answer was up, so it tucked into the notch: a dot in the ear says it's waiting.
    @Published var tucked = false
    @Published var activity: Activity = .idle
    @Published var turns: [Turn] = []
    @Published var input = ""
    @Published var heard = ""
    @Published var level: Float = 0
    @Published var eye = UserDefaults.standard.object(forKey: "shua.eye") as? Bool ?? true { didSet { UserDefaults.standard.set(eye, forKey: "shua.eye") } }
    @Published var muted = UserDefaults.standard.bool(forKey: "shua.muted") { didSet { UserDefaults.standard.set(muted, forKey: "shua.muted") } }
    @Published var playing: Playing?
    @Published var notch = CGSize(width: 200, height: 32)
    @Published var hasNotch = true
    @Published var brainReady = false
    /// Height of the conversation's content, measured by the view; the open panel grows to fit it, up to a cap.
    @Published var talkHeight: CGFloat = 0
    /// Words are arriving right now (set by the controller, cleared 0.35 s after the last piece): the notch grows with a
    /// short ease per line then, and with its spring for everything else (a card, the answer's buttons).
    @Published var writing = false
    @Published var loved = false
    /// The Mac is locked: questions go to Shua in its locked mode, and the lock card is where they show.
    @Published var locked = false

    // Calls into the controller.
    var submit: (String) -> Void = { _ in }
    /// Runs one of the shelf's file actions on the dropped files.
    var fileAction: (FileAction) -> Void = { _ in }
    var talk: () -> Void = {}
    var stop: () -> Void = {}
    var answer: (String, Bool) -> Void = { _, _ in }
    /// The plan card: change it (strike a step, move one up), then go or stop.
    var editPlan: ((inout PlanEdit) -> Void) -> Void = { _ in }
    var decidePlan: (Bool) -> Void = { _ in }
    /// When an untouched plan starts by itself (nil once you've touched it).
    @Published var planDeadline: Date?
    /// "Watch me" is on: Shua is noting what you click (a red dot in the ear).
    @Published var watching = false
    var media: (String) -> Void = { _ in }
    var seek: (Double) -> Void = { _ in }
    /// The player's smarter controls: shuffle and repeat as the player reports them, the Mac's volume, a sleep timer.
    @Published var shuffle = false
    @Published var repeatMode = "off"
    @Published var volume: Double = 50
    @Published var sleepUntil: Date?
    var mediaDo: ([String: Any]) -> Void = { _ in }
    /// Guest mode: someone else is using the Mac.
    @Published var guest = false
    var setGuest: (Bool) -> Void = { _ in }
    var setVolume: (Double) -> Void = { _ in }
    var setSleep: (MediaSmart.Sleep?) -> Void = { _ in }
    var readPlayerModes: () -> Void = {}
    var openPlayer: () -> Void = {}
    var openSettings: () -> Void = {}
    /// The chat window, ready to type in.
    var openChat: () -> Void = {}
    var openChats: () -> Void = {}
    /// Ask from the app's Chats page (the notch stays as it is).
    var submitInApp: (String) -> Void = { _ in }
    /// Ask from the lock card: answered aloud.
    var askLock: (String) -> Void = { _ in }
    var cancelTimer: () -> Void = {}
    var pauseTimer: () -> Void = {}
    var adjustTimer: (Double) -> Void = { _ in }
    var scrubTimer: (Double) -> Void = { _ in }
    var showToday: () -> Void = {}
    var party: () -> Void = {}
    var openActivity: (LiveActivity, Bool) -> Void = { _, _ in }
    var startTimer: (Double, String?) -> Void = { _, _ in }
    @Published var timer: LiveTimer?
    /// Files dropped on the notch, waiting to go with the next question.
    @Published var attachments: [URL] = [] { didSet { if attachments.isEmpty { shelfJobs = [] } } }
    /// What the shelf has done with the dropped files, newest last: progress while it runs, then the new files.
    @Published var shelfJobs: [ShelfJob] = []
    /// Lyrics open under the player (notch peek and the lock screen).
    @Published var showLyrics = UserDefaults.standard.bool(forKey: "shua.lyricsOpen") { didSet { UserDefaults.standard.set(showLyrics, forKey: "shua.lyricsOpen") } }
    /// The pointer is over the resting notch: it leans out a little to meet it, before it opens.
    @Published var hover = false
    /// A peek Shua opened by itself (a Focus change, a timer, launch) starts as a slim strip; your pointer on it (or a
    /// peek you asked for by resting on the notch) shows the full player and tiles.
    @Published var peekCompact = false
    /// The full player's More row (favourite, shuffle, repeat, sleep, volume, lyrics).
    @Published var playerMore = false
    struct ShelfJob: Identifiable, Equatable {
        let id = UUID()
        var title: String
        var symbol: String
        var progress: Double?
        var running = true
        var ok = true
        var message = ""
        var outputs: [URL] = []
    }
    @Published var dropHover = false
    /// What's being dragged over the notch (shown fanned out in the drop zone).
    @Published var dropPreview: [URL] = []
    /// The dropped files are being swallowed into the notch (the moment between letting go and the shelf).
    @Published var swallowing = false
    /// The camera is on (Shua is looking through it): the notch shows a green dot.
    @Published var cameraOn = false
    /// Look to talk: how far a glance at the notch has charged (0…1); the notch glows with it.
    @Published var gaze: Double = 0
    /// Teaching Shua your look: the step's words and its 0…1 progress, shown in the notch.
    @Published var lookLesson: LookLesson?
    var calibrateLook: () -> Void = {}
    /// Background jobs running now (builds, reviews, research): what each is doing, live.
    struct LiveTask: Equatable, Identifiable { let id: String; var title: String; var step: String }
    @Published var tasks: [LiveTask] = []
    /// Live Activities (downloads, flights, deliveries, scores): newest last.
    @Published var activities: [LiveActivity] = []
    var endActivity: (String) -> Void = { _ in }
    var newChat: () -> Void = {}
    var close: () -> Void = {}
    var open: () -> Void = {}

    static let ear: CGFloat = 60
    /// Each side of the camera when open: 24 padding + five 24 pt buttons with 2 pt gaps (128) + room to breathe.
    /// The panel is sized from this, so the header's buttons can never be pushed under the notch.
    static let openSide: CGFloat = 24 + 128 + 14

    /// The answer area's tallest: room for a card when Shua drew one, otherwise a few lines.
    /// Everything in the open panel that isn't the answer: the input bar and padding, plus the strips above it.
    private var openChrome: CGFloat {
        // Top padding, the foot (a typing bar, or just the talk and Chat buttons), bottom padding.
        var body: CGFloat = 8 + (Prefs.shared.notchChat ? 44 : NotchFooter.height + 2) + 14
        if playing != nil { body += 40 }
        if !attachments.isEmpty { body += 34 + 38 }
        if !shelfJobs.isEmpty { body += 34 }
        if !tasks.isEmpty { body += 34 }
        body += CGFloat(min(activities.count, 2)) * 42
        return body
    }

    /// The tallest the notch's window lets the whole panel be (NotchController sizes its window from this).
    static let canvasHeight: CGFloat = 800

    /// The answer area's tallest: room for a card when Shua drew one, otherwise a few lines. It always leaves the
    /// rest of the panel on screen and inside the notch's window, so nothing is ever cut off: longer answers scroll.
    var answerLimit: CGFloat {
        let screen = (NSScreen.main?.frame.height ?? 900) - 110
        let room = min(screen, Self.canvasHeight - 56) - notch.height - openChrome - 10
        return max(120, min(room, turns.last?.cards.isEmpty == false ? (Prefs.shared.notchChat ? 480 : 540) : (Prefs.shared.notchChat ? 260 : 290)))
    }

    var live: Bool { tucked || mood == .happy || mood == .proud || mood == .sorry || !activities.isEmpty || swiped != nil || activity != .idle || playing?.playing == true || timer != nil || dropHover }

    /// The shape's size now. The middle `notch.width` is the camera housing: nothing is drawn there but black.
    /// The peek card's size, whatever the notch is showing now.
    /// The pinned tiles sit under the peek when any are chosen (not on the lock screen, not for a guest).
    var shelfShown: Bool { !locked && !Guest.on && !shelfTiles.isEmpty }
    /// `SHUACREW_SHELF` ("" for none) stands in for the saved choice in test runs, so they can be compared.
    static let shelfOverride = ProcessInfo.processInfo.environment["SHUACREW_SHELF"]
    var shelfTiles: [ShelfTile] { ShelfTile.parse(Self.shelfOverride ?? Prefs.shared.shelf) }

    var peekSize: CGSize {
        if let brief { return CGSize(width: max(notch.width + Self.ear * 2 + 170, 520), height: notch.height + 122 + CGFloat(min(brief.items.count, 7)) * 48) }
        if wakeGlance { return CGSize(width: max(notch.width + Self.ear * 2 + 130, 490), height: notch.height + 84 + (offer == nil ? 0 : 62)) }
        let extra = CGFloat(min(activities.count, 3)) * 42 + (timer == nil ? 0 : 52)
        if peekCompact {
            return CGSize(width: max(notch.width + Self.ear * 2 + 70, 420), height: notch.height + extra + (playing == nil ? 70 : IslandMini.height + 12))
        }
        if playing == nil {
            return CGSize(width: max(notch.width + Self.ear * 2 + 130, 490), height: notch.height + extra + 70)
        }
        if playing != nil {
            // The cover starts in the band, so the player's height counts from the top of the panel.
            let player = max(IslandPlayer.height(more: playerMore, lyrics: showLyrics && LyricsStore.enabled), notch.height + 120)
            return CGSize(width: max(notch.width + Self.ear * 2 + 150, 500), height: player + extra + (extra > 0 ? 8 : 0))
        }
        let rows = CGFloat(min(activities.count, 3)) * 42 + (timer == nil ? 0 : 52) + (shelfShown ? Shelf.height : 0)
        return CGSize(width: max(notch.width + Self.ear * 2 + 130, 490), height: notch.height + rows + (playing == nil ? 112 : 206 + (showLyrics && LyricsStore.enabled ? 210 : 0)))
    }

    /// The open panel's size, whatever the notch is showing now (the panel is kept laid out at this size while hidden).
    var openSize: CGSize {
        // Input bar + padding, plus whatever sits above it: the now-playing strip, then suggestions or the answer.
        var body = openChrome
        if showClips { return CGSize(width: max(notch.width + 310, 580, notch.width - 16 + 2 * Self.openSide) + Prefs.shared.notchSize.extra, height: notch.height + body + 280) }
        // Only the latest exchange lives here (the app keeps the rest), so the notch stays small.
        // No suggestion chips: an empty conversation is just the field.
        body += turns.isEmpty ? 0 : min(max(talkHeight, 40), answerLimit) + 10
        return CGSize(width: max(notch.width + 310, 580, notch.width - 16 + 2 * Self.openSide) + Prefs.shared.notchSize.extra, height: notch.height + body)
    }
    var openWidth: CGFloat { openSize.width }

    var size: CGSize {
        switch mode {
        case .rest:
            // A glance charging opens the ears part way, so looking visibly "wakes" the notch before it listens.
            if dropHover || swallowing {
                // A drop zone grows out of the notch to catch the files.
                return CGSize(width: max(notch.width + Self.ear * 2 + 150, 380), height: notch.height + 78)
            }
            let lean: CGFloat = hover ? 1 : 0
            return live ? CGSize(width: notch.width + Self.ear * 2 + 10 * lean, height: notch.height + 3 * lean)
                : CGSize(width: notch.width + Self.ear * 1.2 * gaze + 22 * lean, height: notch.height + 3 * lean)
        case .peek: return peekSize
        case .listen:
            // One line of words, a second once you've said a sentence's worth: it grows downward as you talk.
            return CGSize(width: max(notch.width + Self.ear * 2 + 150, 470), height: notch.height + (heard.count > 46 ? 92 : 70))
        case .open: return openSize
        }
    }

    /// Resting with something live in the ears, the corners round off like an island.
    var bottomRadius: CGFloat { mode == .rest ? (live || playing?.playing == true ? 14 : hasNotch ? 10 : 12) : mode == .peek ? 26 : mode == .listen ? 24 : 28 }

    var statusLine: String {
        switch activity {
        case .idle: if let f = FocusWatch.shared.active, FocusWatch.enabled { return "\(f.name) Focus · quiet" }
            return brainReady ? "Ready" : "Waking up…"
        case .listening: return "Listening"
        case .thinking(let label): return label
        case .speaking: return "Speaking"
        }
    }
}

// MARK: - Look

enum Theme {
    /// The accent (eyes, glows, buttons) and its deeper partner, from Settings → Appearance (electric blue by default).
    /// While a Focus is on, Shua takes the Focus's colour (FocusWatch).
    @MainActor static var accent: Color { FocusWatch.shared.tint ?? Prefs.shared.accent.colors.0 }
    @MainActor static var deep: Color { Prefs.shared.accent.colors.1 }
    @MainActor static var glow: LinearGradient { LinearGradient(colors: [accent, deep], startPoint: .topLeading, endPoint: .bottomTrailing) }
    /// The glass edge: light catching the top, fading to an accent hint at the bottom.
    @MainActor static var rim: LinearGradient { LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.05), accent.opacity(0.22)], startPoint: .top, endPoint: .bottom) }
    static let ink = Color.white
    static let dim = Color.white.opacity(0.70)
    static let faint = Color.white.opacity(0.08)
    static let line = Color.white.opacity(0.10)
    /// San Francisco as Apple sets it: the standard design (not rounded), which the system switches between its Text
    /// and Display cuts and tracks by size on its own. Regular reads a touch light on dark glass, so it's nudged up.
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight == .regular && size < 14 ? .medium : weight, design: .default) }
    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.82) // quick, with a little give at the end (was 0.46/0.76: it took half a second to land)
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.72)
    /// Summoning by voice: quick out of the notch with a soft overshoot, so it feels like it's leaning in to hear you.
    static let island = Animation.spring(response: 0.3, dampingFraction: 0.78, blendDuration: 0.1)

    static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// The average colour of an image, lifted so it reads on black.
    @MainActor static func tint(of image: NSImage) -> Color {
        var rect = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return accent }
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return accent }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let c = NSColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
        // Grey covers (black-and-white art) keep Shua's blue; colour covers get their own hue, bright and rich.
        if sat < 0.12 { return accent }
        return Color(nsColor: NSColor(hue: h, saturation: min(1, max(0.45, sat * 1.25)), brightness: max(0.85, b), alpha: 1))
    }
}

/// The notch's outline: flared top corners that melt into the menu bar, rounded bottom corners. Animates both radii.
struct NotchShape: Shape {
    var top: CGFloat
    var bottom: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(top, bottom) }
        set { top = newValue.first; bottom = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let t = min(top, r.width / 4), b = min(bottom, (r.width - 2 * t) / 2, r.height - t)
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY + t), control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: r.maxY), control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.maxY - b), control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - t, y: r.minY))
        p.closeSubpath()
        return p
    }
}
