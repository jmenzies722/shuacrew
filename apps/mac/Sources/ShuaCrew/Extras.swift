import AppKit
import SwiftUI

/// A live timer in the notch: counts down beside the camera, chimes and speaks when it's done.
struct LiveTimer: Equatable {
    var label: String
    var end: Date
    var total: TimeInterval
    /// Paused: this much is left, and the clock stands still.
    var pausedLeft: TimeInterval? = nil
    func left(at now: Date) -> TimeInterval { pausedLeft ?? max(0, end.timeIntervalSince(now)) }
    func progress(at now: Date) -> Double { total > 0 ? 1 - left(at: now) / total : 1 }
    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The ring and time for a running timer, used in the notch's ears and on the lock card.
struct TimerRing: View {
    var timer: LiveTimer
    var size: CGFloat = 16
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            ZStack {
                Circle().stroke(Color.white.opacity(0.15), lineWidth: size * 0.14)
                Circle().trim(from: 0, to: 1 - timer.progress(at: ctx.date))
                    .stroke(Theme.glow, style: StrokeStyle(lineWidth: size * 0.14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: Theme.accent.opacity(0.7), radius: 3)
            }
            .frame(width: size, height: size)
        }
    }
}

struct TimerText: View {
    var timer: LiveTimer
    var size: CGFloat = 12
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            Text(LiveTimer.clock(timer.left(at: ctx.date)))
                .font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(timer.left(at: ctx.date) < 10 ? Color.orange : Theme.ink)
                .contentTransition(.numericText(countsDown: true))
        }
    }
}

/// The notch's view host, which also takes files dropped on the notch: they go to Shua with your next question.
final class DropHost<Content: View>: NSHostingView<Content> {
    var onHover: (Bool) -> Void = { _ in }
    /// The files being dragged over the notch, so it can show them before they're dropped.
    var onPreview: ([URL]) -> Void = { _ in }
    var onDrop: ([URL]) -> Void = { _ in }

    required init(rootView: Content) {
        super.init(rootView: rootView)
        registerForDraggedTypes([.fileURL])
    }
    @MainActor required init?(coder: NSCoder) { fatalError() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onPreview(sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
        onHover(true)
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingExited(_ sender: NSDraggingInfo?) { onHover(false) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { onHover(false); return false }
        onDrop(urls)
        return true
    }
}

/// A soft beat for the music visuals (a steady pulse, not read from the audio).
enum Pulse {
    /// 0…1, swelling to each beat and easing back: smooth all the way round (a kick-drum snap read as a flicker).
    static func value(_ t: TimeInterval, bpm: Double = 112) -> CGFloat {
        let phase = (t * bpm / 60).truncatingRemainder(dividingBy: 1)
        return CGFloat(pow(0.5 + 0.5 * cos(2 * .pi * phase), 2))
    }
}
