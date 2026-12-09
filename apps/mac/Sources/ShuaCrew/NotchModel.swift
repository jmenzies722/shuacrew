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
    }
    struct Playing: Equatable {
        var title: String, artist: String, app: String
        var playing: Bool
        var art: NSImage?
        static func == (a: Playing, b: Playing) -> Bool { a.title == b.title && a.artist == b.artist && a.playing == b.playing && (a.art == nil) == (b.art == nil) }
    }

    @Published var mode: Mode = .rest
    @Published var activity: Activity = .idle
    @Published var turns: [Turn] = []
    @Published var input = ""
    @Published var heard = ""
    @Published var level: Float = 0
    @Published var eye = UserDefaults.standard.bool(forKey: "shua.eye") { didSet { UserDefaults.standard.set(eye, forKey: "shua.eye") } }
    @Published var muted = UserDefaults.standard.bool(forKey: "shua.muted") { didSet { UserDefaults.standard.set(muted, forKey: "shua.muted") } }
    @Published var playing: Playing?
    @Published var notch = CGSize(width: 200, height: 32)
    @Published var hasNotch = true
    @Published var brainReady = false

    // Calls into the controller.
    var submit: (String) -> Void = { _ in }
    var talk: () -> Void = {}
    var stop: () -> Void = {}
    var answer: (String, Bool) -> Void = { _, _ in }
    var media: (String) -> Void = { _ in }
    var newChat: () -> Void = {}
    var close: () -> Void = {}
    var open: () -> Void = {}

    static let ear: CGFloat = 46

    var live: Bool { activity != .idle || playing?.playing == true }

    /// The shape's size now. The middle `notch.width` is the camera housing: nothing is drawn there but black.
    var size: CGSize {
        switch mode {
        case .rest:
            return live ? CGSize(width: notch.width + Self.ear * 2, height: notch.height) : notch
        case .peek:
            return CGSize(width: max(notch.width + Self.ear * 2 + 40, 470), height: notch.height + 112)
        case .open:
            let body: CGFloat = turns.isEmpty ? 196 : 430
            return CGSize(width: max(notch.width + 300, 640), height: notch.height + body)
        }
    }

    var bottomRadius: CGFloat { mode == .rest ? (hasNotch ? 10 : 12) : mode == .peek ? 24 : 30 }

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
    static let amber = Color(red: 1.0, green: 0.71, blue: 0.28)
    static let ember = Color(red: 1.0, green: 0.48, blue: 0.10)
    static let glow = LinearGradient(colors: [amber, ember], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let ink = Color.white
    static let dim = Color.white.opacity(0.55)
    static let faint = Color.white.opacity(0.08)
    static let line = Color.white.opacity(0.10)
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight, design: .rounded) }
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.80)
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
