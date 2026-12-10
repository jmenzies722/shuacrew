import AppKit
import ScreenCaptureKit
import ShuaCrewCore
import Vision

/// Screen rewind (`shua.rewind`, off by default): every 30 seconds the front window's words are read on this Mac and
/// kept in memory for 30 minutes, so Shua can answer "what was that error earlier?". No pictures are kept, nothing
/// touches the disk, private and work apps are never read (`Rewind.privateApps`), and it stops while the Mac is
/// locked or the camera/mic is in a call. Turning it off forgets everything at once.
@MainActor
final class ScreenRewind {
    static let shared = ScreenRewind()
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "shua.rewind") }

    private var store = Rewind()
    private var timer: Timer?
    private var busy = false
    var locked = false { didSet { if locked { /* nothing read while locked */ } } }
    /// Windows that are Shua's own (never read).
    var ownWindows: () -> [Int] = { [] }

    func start() {
        timer?.invalidate()
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in Task { @MainActor in await self?.tick() } }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    var count: Int { store.moments.count }
    func forget() { store.forget() }

    private func tick() async {
        guard Self.enabled else { if !store.moments.isEmpty { store.forget() }; return }
        guard !locked, !busy, !Guest.on else { return }
        _ = await readNow()
    }

    /// Reads the front window's words once. Returns how many lines were kept (0 when the window is private).
    @discardableResult
    func readNow(at now: Date = Date()) async -> Int {
        guard let app = NSWorkspace.shared.frontmostApplication, let name = app.localizedName else { return 0 }
        let title = Self.frontTitle(pid: app.processIdentifier)
        // Decided before anything is captured: a private window is never even photographed.
        guard Rewind.allowed(app: name, window: title) else { return 0 }
        busy = true; defer { busy = false }
        guard let image = await Self.capture(pid: app.processIdentifier, skip: Set(ownWindows())) else { return 0 }
        let text = await Task.detached(priority: .utility) { Self.read(image) }.value
        let before = store.moments.last
        store.add(app: name, window: title, text: text, at: now)
        guard let last = store.moments.last, last != before || before == nil else { return 0 }
        return last.text.split(separator: "\n").count
    }

    private static func frontTitle(pid: pid_t) -> String {
        let ax = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax, 0.3)
        var w: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &w) == .success, let w else { return "" }
        var t: CFTypeRef?
        AXUIElementCopyAttributeValue(w as! AXUIElement, kAXTitleAttribute as CFString, &t)
        return t as? String ?? ""
    }

    /// The front app's largest window only (not the whole screen: whatever else is showing is none of rewind's business).
    private static func capture(pid: pid_t, skip: Set<Int>) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return nil }
        let mine = content.windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 && !skip.contains(Int($0.windowID)) && $0.frame.width > 200 && $0.frame.height > 120 }
        guard let window = mine.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { return nil }
        let config = SCStreamConfiguration()
        let scale = min(2, 2200 / max(window.frame.width, 1))
        config.width = Int(window.frame.width * scale); config.height = Int(window.frame.height * scale)
        config.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config)
    }

    nonisolated private static func read(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast // a window every 30 s: light on the processor matters more than the last few words
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// For the brain's `rewind` tool.
    func answer(query: String, minutes: Double?) -> String {
        guard Self.enabled else { return "Screen rewind is turned off (Settings → Screen & Camera → Screen rewind). Nothing has been kept. Tell the owner they can turn it on; don't guess what was on screen." }
        let now = Date()
        let hits = store.search(query, minutes: minutes, now: now)
        guard !hits.isEmpty else { return store.moments.isEmpty ? "Rewind is on but hasn't seen anything yet (it reads the front window every 30 seconds, never private or work apps)." : "Nothing on screen in the last \(Int(minutes ?? 30)) minutes matches “\(query)”. Rewind keeps 30 minutes and skips private and work apps." }
        let clock = DateFormatter(); clock.dateFormat = "HH:mm"
        return hits.map { h in
            let ago = Int(now.timeIntervalSince(h.moment.to) / 60)
            return "[\(clock.string(from: h.moment.from)), \(ago == 0 ? "just now" : "\(ago) min ago"), \(h.moment.app)\(h.moment.window.isEmpty ? "" : " — \(h.moment.window.prefix(60))")]\n" + h.lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    /// Snapshot runs only: one real read of the front window, reporting counts only (never the words).
    func rehearse() async -> String {
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        let title = NSWorkspace.shared.frontmostApplication.map { Self.frontTitle(pid: $0.processIdentifier) } ?? ""
        let allowed = Rewind.allowed(app: front, window: title)
        let lines = await readNow()
        let found = store.search("", now: Date()).count
        store.forget()
        return "rewind rehearsal: front app \(front), allowed \(allowed), kept \(lines) lines in memory, searchable moments \(found), forgotten after (\(store.moments.count) left); off by default: \(!Self.enabled)"
    }
}
