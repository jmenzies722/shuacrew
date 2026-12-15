import AppKit

/// Guide mode ("show me how"): Shua's hands never click, type or press keys. It points at each control (the ghost
/// ring plus a mark), says what to do, and watches the screen until you've done it. Off by default; `shua.guide`.
enum Guide {
    static let key = "shua.guide"
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    /// What the brain is told when a hand action is refused because guide mode is on.
    static func refusal(_ what: String) -> String {
        "Guide mode is on, so \(what) was not done: the owner does every click and keystroke themselves. " +
        "Point at the next control (point, by label or x/y), tell them in one short line what to do there, then " +
        "wait for it with do: [{do: 'wait', for: '<text that appears once it is done>', ms: 60000}] and continue step by step."
    }
}

/// Esc twice within half a second, in any app: stop whatever Shua is doing (hands, thinking, speaking).
/// Shua's own synthetic Esc presses don't count.
@MainActor
final class DoubleEsc {
    static let shared = DoubleEsc()
    private var last = Date.distantPast
    private var monitors: [Any] = []
    var onStop: () -> Void = {}

    func start() {
        guard monitors.isEmpty else { return }
        let seen: (NSEvent) -> Void = { [weak self] e in
            guard e.keyCode == 53, !e.isARepeat else { return }
            if let src = e.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID), src == Int64(getpid()) { return }
            Task { @MainActor in self?.pressed() }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: seen) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in seen(e); return e }) { monitors.append(l) }
    }

    func press() { pressed() }
    private func pressed() {
        let now = Date()
        // A third press right after a stop starts a new pair; it doesn't count as another double.
        guard now.timeIntervalSince(last) < 0.5 else { last = now; return }
        last = .distantPast
        Log.line("double Esc: stop")
        onStop()
    }
}
