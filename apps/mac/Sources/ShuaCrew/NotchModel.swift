import AppKit
import SwiftUI

/// Everything the notch shows. The controller changes it; the views only read it and call back.
@MainActor
final class NotchModel: ObservableObject {
    enum Mode { case rest, peek, open }
    enum Activity: Equatable { case idle, listening, thinking(String), speaking }

    struct Confirm: Equatable { let id: String; let reason: String; let detail: String }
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
        var ms: Int?
        /// Asked from the lock screen (the lock card shows it; Shua could only answer, search, and run music then).
        var onLock = false
        /// Interactive cards Shua drew with this answer.
        var cards: [AnswerCard] = []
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

    @Published var mode: Mode = .rest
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
    @Published var loved = false
    /// The Mac is locked: questions go to Shua in its locked mode, and the lock card is where they show.
    @Published var locked = false

    // Calls into the controller.
    var submit: (String) -> Void = { _ in }
    var talk: () -> Void = {}
    var stop: () -> Void = {}
    var answer: (String, Bool) -> Void = { _, _ in }
    var media: (String) -> Void = { _ in }
    var seek: (Double) -> Void = { _ in }
    var openPlayer: () -> Void = {}
    var openSettings: () -> Void = {}
    var openChats: () -> Void = {}
    /// Ask from the app's Chats page (the notch stays as it is).
    var submitInApp: (String) -> Void = { _ in }
    /// Ask from the lock card: answered aloud.
    var askLock: (String) -> Void = { _ in }
    var cancelTimer: () -> Void = {}
    var startTimer: (Double, String?) -> Void = { _, _ in }
    @Published var timer: LiveTimer?
    /// Files dropped on the notch, waiting to go with the next question.
    @Published var attachments: [URL] = []
    @Published var dropHover = false
    /// The camera is on (Shua is looking through it): the notch shows a green dot.
    @Published var cameraOn = false
    /// Look to talk: how far a glance at the notch has charged (0…1); the notch glows with it.
    @Published var gaze: Double = 0
    /// Teaching Shua your look: the step's words and its 0…1 progress, shown in the notch.
    @Published var lookLesson: LookLesson?
    var calibrateLook: () -> Void = {}
    var newChat: () -> Void = {}
    var close: () -> Void = {}
    var open: () -> Void = {}

    static let ear: CGFloat = 60
    /// Each side of the camera when open: 24 padding + five 24 pt buttons with 2 pt gaps (128) + room to breathe.
    /// The panel is sized from this, so the header's buttons can never be pushed under the notch.
    static let openSide: CGFloat = 24 + 128 + 14

    /// The answer area's tallest: room for a card when Shua drew one, otherwise a few lines.
    var answerLimit: CGFloat { turns.last?.cards.isEmpty == false ? 330 : 190 }

    var live: Bool { activity != .idle || playing?.playing == true || timer != nil || dropHover }

    /// The shape's size now. The middle `notch.width` is the camera housing: nothing is drawn there but black.
    var size: CGSize {
        switch mode {
        case .rest:
            // A glance charging opens the ears part way, so looking visibly "wakes" the notch before it listens.
            return live ? CGSize(width: notch.width + Self.ear * 2, height: notch.height) : CGSize(width: notch.width + Self.ear * 1.2 * gaze, height: notch.height)
        case .peek:
            return CGSize(width: max(notch.width + Self.ear * 2 + 90, 440), height: notch.height + (playing == nil ? 112 : 170))
        case .open:
            // Input bar + padding, plus whatever sits above it: the now-playing strip, then suggestions or the answer.
            var body: CGFloat = 8 + 44 + 14
            if playing != nil { body += 40 }
            if !attachments.isEmpty { body += 34 }
            // Only the latest exchange lives here (the app keeps the rest), so the notch stays small.
            body += turns.isEmpty ? 38 : min(max(talkHeight, 40), answerLimit) + 10
            return CGSize(width: max(notch.width + 250, 500, notch.width - 16 + 2 * Self.openSide) + Prefs.shared.notchSize.extra, height: notch.height + body)
        }
    }

    var bottomRadius: CGFloat { mode == .rest ? (hasNotch ? 10 : 12) : mode == .peek ? 26 : 28 }

    var statusLine: String {
        switch activity {
        case .idle: return brainReady ? "Ready" : "Waking up…"
        case .listening: return "Listening"
        case .thinking(let label): return label
        case .speaking: return "Speaking"
        }
    }
}

// MARK: - Look

enum Theme {
    /// The accent (eyes, glows, buttons) and its deeper partner, from Settings → Appearance (electric blue by default).
    @MainActor static var accent: Color { Prefs.shared.accent.colors.0 }
    @MainActor static var deep: Color { Prefs.shared.accent.colors.1 }
    @MainActor static var glow: LinearGradient { LinearGradient(colors: [accent, deep], startPoint: .topLeading, endPoint: .bottomTrailing) }
    /// The glass edge: light catching the top, fading to an accent hint at the bottom.
    @MainActor static var rim: LinearGradient { LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.05), accent.opacity(0.22)], startPoint: .top, endPoint: .bottom) }
    static let ink = Color.white
    static let dim = Color.white.opacity(0.55)
    static let faint = Color.white.opacity(0.08)
    static let line = Color.white.opacity(0.10)
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight, design: .rounded) }
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.80)
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.72)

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
