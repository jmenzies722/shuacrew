import AppKit
import ApplicationServices
import CoreImage
import ScreenCaptureKit
import ShuaCrewCore

/// Shua's live eyes while it drives: a ScreenCaptureKit stream of the display (Shua's own windows left out), several
/// frames a second, kept only in memory. The newest frame replaces the last and nothing is written to disk. macOS
/// shows its recording indicator while it runs.
///
/// Each frame also leaves a tiny brightness grid (`FrameSignature`, read straight from the pixel buffer on the capture
/// queue, a few microseconds), so "has the screen settled since that click?" is answered from the stream instead of a
/// fixed sleep and a fresh screenshot. That is where the speed comes from: the hands wait exactly as long as the app
/// takes, and the picture the brain gets next is already here.
@MainActor
final class LiveScreen: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "shuacrew.live-screen")
    private let context = CIContext()
    /// The newest frame, kept unconverted: turning it into an image costs GPU time, so that happens only when Shua
    /// actually looks (frame()), never for every frame.
    private var latest: CIImage?
    private(set) var latestAt = Date.distantPast
    private(set) var signature: FrameSignature?
    private(set) var signatureAt: TimeInterval = 0
    private(set) var screen: NSScreen?
    /// Size of the frames in pixels (what x/y in a picture from here mean).
    private(set) var size = CGSize.zero
    var running: Bool { stream != nil }
    var onStop: ((String?) -> Void)?

    func start(on screen: NSScreen, excluding windowNumbers: [Int], fps: Int = 8) async throws {
        stop()
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == number }) ?? content.displays.first else { throw LiveError.noDisplay }
        let mine = content.windows.filter { w in windowNumbers.contains(Int(w.windowID)) }
        let config = SCStreamConfiguration()
        // The same size a look sends (1568 px on the long side): what the model reads well, a fraction of Retina.
        let longest = 1568.0
        let scale = min(1, longest / Double(max(display.width, display.height)))
        config.width = Int(Double(display.width) * scale)
        config.height = Int(Double(display.height) * scale)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, min(fps, 15))))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = true
        config.queueDepth = 4
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: mine), configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
        self.screen = screen
        self.size = CGSize(width: config.width, height: config.height)
        signatureAt = ProcessInfo.processInfo.systemUptime
    }

    func stop() {
        guard let stream else { return }
        self.stream = nil
        latest = nil
        signature = nil
        Task { try? await stream.stopCapture() }
    }

    /// The newest frame, if it's fresh enough to trust. A still screen sends no new frames, so "fresh" means the
    /// stream is alive, not that the picture changed.
    func frame(maxAge: TimeInterval = 3) -> CGImage? {
        guard let latest, running || Date().timeIntervalSince(latestAt) <= maxAge else { return nil }
        return context.createCGImage(latest, from: latest.extent)
    }

    /// Wait for the screen to stop moving (an app reacting to a click, a page loading, a sheet sliding in).
    /// Returns whether anything moved at all, and how long it took.
    func settle(quiet: TimeInterval = 0.25, limit: TimeInterval = 1.6) async -> (moved: Bool, ms: Int) {
        let start = ProcessInfo.processInfo.systemUptime
        var watch = Settle(at: start, quiet: quiet, limit: limit)
        var seenAt = signatureAt
        while running {
            try? await Task.sleep(for: .milliseconds(33))
            let now = ProcessInfo.processInfo.systemUptime
            var state = watch.state(at: now)
            if signatureAt != seenAt, let sig = signature { seenAt = signatureAt; state = watch.feed(sig, at: signatureAt) }
            if state != .waiting { return (watch.moved, Int((now - start) * 1000)) }
        }
        return (false, 0)
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid, let pixels = buffer.imageBuffer else { return }
        // Only complete frames: ScreenCaptureKit also sends "idle" buffers when nothing changed.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let raw = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw), status != .complete { return }
        let sig = Self.signature(of: pixels)
        let at = ProcessInfo.processInfo.systemUptime
        let image = CIImage(cvPixelBuffer: pixels)
        Task { @MainActor in
            guard self.stream === stream else { return }
            self.latest = image
            self.latestAt = Date()
            if let sig { self.signature = sig; self.signatureAt = at }
        }
    }

    /// A 48×27 grid of brightness samples read straight from a BGRA buffer: no copy, no GPU.
    nonisolated static func signature(of pixels: CVPixelBuffer, columns: Int = 48, rows: Int = 27) -> FrameSignature? {
        guard CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return nil }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels), stride = CVPixelBufferGetBytesPerRow(pixels)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var cells = [UInt8](repeating: 0, count: columns * rows)
        for r in 0..<rows {
            let y = min(height - 1, (r * 2 + 1) * height / (rows * 2))
            for c in 0..<columns {
                let x = min(width - 1, (c * 2 + 1) * width / (columns * 2))
                let p = bytes + y * stride + x * 4
                cells[r * columns + c] = UInt8((Int(p[2]) * 77 + Int(p[1]) * 150 + Int(p[0]) * 29) >> 8)
            }
        }
        return FrameSignature(columns: columns, rows: rows, cells: cells)
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            self.stream = nil
            self.latest = nil
            self.signature = nil
            self.onStop?(error.localizedDescription)
        }
    }

    enum LiveError: LocalizedError { case noDisplay; var errorDescription: String? { "No display to watch." } }
}

/// What's actually on screen, from macOS itself: the frontmost app, its window, and every named control in it with its
/// exact position. Accurate where pixels are ambiguous — Spark can point at or press these by name.
@MainActor
enum ScreenElements {
    private static let interesting: Set<String> = [kAXButtonRole, kAXMenuItemRole, kAXMenuBarItemRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole,
        "AXLink", "AXTab", kAXTextFieldRole, kAXTextAreaRole, "AXSearchField", kAXComboBoxRole, kAXSliderRole, kAXDisclosureTriangleRole,
        "AXMenuButton", "AXDockItem", "AXSegmentedControl", kAXIncrementorRole, "AXSwitch", "AXToggle", kAXImageRole, kAXCellRole]

    /// Every control you could be told to click, positions as fractions of `screen` (from the top-left): the front
    /// window first, then that app's menu bar, the Dock and the menu-bar icons (Wi-Fi, battery, Control Center…), which
    /// live in other processes. Icons without a text name still count, named from their help text or role.
    /// The app whose controls a look reads: the window you can see on top (SparkHands.aim). Nil when that's
    /// ShuaCrew's own window (read through its page instead) or only the desktop.
    static var observedApplication: NSRunningApplication? { SparkHands.target }
    static func identity() -> (pid: Int32, window: String) {
        guard let app = observedApplication else { return (-1, "") }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        let title = element(root, kAXFocusedWindowAttribute).flatMap { string($0, kAXTitleAttribute) } ?? ""
        return (app.processIdentifier, title)
    }

    static func read(on screen: NSScreen) -> [String: Any] {
        guard AXIsProcessTrusted(), let app = observedApplication else { return [:] }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var windowValue: CFTypeRef?
        AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &windowValue)
        let window = windowValue.map { $0 as! AXUIElement }
        let title = window.flatMap { string($0, kAXTitleAttribute) } ?? ""
        var out: [[String: Any]] = []
        walk(window ?? root, on: screen, into: &out, limit: 170, budget: 4000)
        if let menuBar = element(root, kAXMenuBarAttribute) { walk(menuBar, on: screen, into: &out, limit: 200, budget: 200, depth: 2) }
        if let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier {
            walk(AXUIElementCreateApplication(pid), on: screen, into: &out, limit: 260, budget: 600, depth: 4)
        }
        for extras in menuExtras() { walk(extras, on: screen, into: &out, limit: 300, budget: 80, depth: 2) }
        return ["app": app.localizedName ?? "", "window": title, "elements": nameControlCenter(out)]
    }

    /// Every menu-bar icon's owner. macOS 27 moved Wi-Fi, Battery, Focus, the clock and Control Center into
    /// MenuBarAgent (Control Center's own tree is empty now), and each third-party icon (Weather, Frame, Kiro Crew…)
    /// lives in its own app's extras bar — so ask them all, right to left as they sit in the bar.
    /// Asking ~80 apps one by one took a second (≈15 ms each), so they're asked in parallel (≈150 ms), and the dozen
    /// that have an icon are remembered for 30 s — a look after that asks only them.
    private static func menuExtras() -> [AXUIElement] {
        if Date().timeIntervalSince(extrasAt) > 30 {
            let system = ["com.apple.MenuBarAgent", "com.apple.controlcenter", "com.apple.systemuiserver"]
            let pids = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited || system.contains($0.bundleIdentifier ?? "") }.map(\.processIdentifier)
            var have: [pid_t] = []
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: pids.count) { i in
                if extrasBar(pids[i]) != nil { lock.lock(); have.append(pids[i]); lock.unlock() }
            }
            extrasPids = have; extrasAt = Date()
        }
        return extrasPids.compactMap(extrasBar)
    }
    private static var extrasPids: [pid_t] = [], extrasAt = Date.distantPast
    private nonisolated static func extrasBar(_ pid: pid_t) -> AXUIElement? {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.15) // one hung app must not stall Spark's look at the screen
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, "AXExtrasMenuBar" as CFString, &v) == .success, let v else { return nil }
        return (v as! AXUIElement)
    }

    private static func walk(_ start: AXUIElement, on screen: NSScreen, into out: inout [[String: Any]], limit: Int, budget: Int, depth maxDepth: Int = 40) {
        let mainHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height, f = screen.frame
        var queue: [(AXUIElement, Int)] = [(start, 0)], seen = 0
        while !queue.isEmpty, seen < budget, out.count < limit {
            let (el, depth) = queue.removeFirst(); seen += 1
            let role = string(el, kAXRoleAttribute) ?? ""
            if interesting.contains(role), let c = frame(el), c.width > 2, c.height > 2 {
                // Global top-left points → this screen's fractions from its top-left.
                let appKitY = mainHeight - c.midY
                let x = (c.midX - f.minX) / f.width, y = (f.maxY - appKitY) / f.height
                let subroleRaw = string(el, kAXSubroleAttribute) ?? ""
                // A menu-bar icon macOS has tucked away (no room, or behind the notch) reports a spot off in a corner:
                // it isn't on screen, so it can't be pointed at or clicked.
                let tucked = subroleRaw == "AXMenuExtra" && (c.minY - (mainHeight - f.maxY) > 60 || c.width > f.width / 3)
                if !tucked, (0...1).contains(x), (0...1).contains(y), let name = label(el, role: role) {
                    // Its size too (fractions), so a highlight can hug the real control instead of the model's guess.
                    let w = min(1, c.width / f.width), h = min(1, c.height / f.height)
                    let subrole = subroleRaw.replacingOccurrences(of: "AX", with: "").lowercased()
                    out.append(["name": name, "role": subrole == "menuextra" ? "menuextra" : role.replacingOccurrences(of: "AX", with: "").lowercased(),
                                "x": (x * 10000).rounded() / 10000, "y": (y * 10000).rounded() / 10000, "w": (w * 10000).rounded() / 10000, "h": (h * 10000).rounded() / 10000])
                }
            }
            guard depth < maxDepth else { continue }
            var children: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children) == .success, let list = children as? [AXUIElement] { queue.append(contentsOf: list.map { ($0, depth + 1) }) }
        }
    }

    /// What to call a control: its title or description, else its help text or identifier, else what kind of control it
    /// is ("button", "image") — so icon-only buttons are listed too. Plain images and cells only when they're named.
    private static func label(_ el: AXUIElement, role: String) -> String? {
        let clean = { (s: String?) -> String? in s.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty || $0.count >= 80 ? nil : $0 } }
        // macOS 27's own menu-bar icons (in MenuBarAgent) carry no title or description at all — only an identifier
        // like com.apple.menuextra.wifi. Name them as you see them, or Spark can't tell Wi-Fi from Battery.
        if let id = string(el, "AXIdentifier"), id.hasPrefix("com.apple.menuextra.") { return systemExtra(String(id.dropFirst("com.apple.menuextra.".count))) }
        if let named = [kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue", kAXValueAttribute].lazy.compactMap({ clean(string(el, $0)) }).first { return named }
        if role == kAXImageRole || role == kAXCellRole { return nil }
        if let hint = [kAXHelpAttribute, "AXIdentifier"].lazy.compactMap({ clean(string(el, $0)) }).first(where: { !$0.hasPrefix("_NS:") }) { return hint }
        return clean(string(el, kAXRoleDescriptionAttribute)).map { "\($0) (unlabelled icon)" }
    }
    /// The name you'd use for each of macOS's own menu-bar icons, from the last part of its identifier.
    static func systemExtra(_ key: String) -> String {
        let names = ["wifi": "Wi-Fi", "bluetooth": "Bluetooth", "battery": "Battery", "clock": "Clock (date and time)", "controlcenter": "Control Center",
                     "focusmode": "Focus", "audiovideo": "Camera or microphone in use", "facetime": "FaceTime", "sound": "Sound", "airdrop": "AirDrop",
                     "display": "Display", "nowplaying": "Now Playing", "screenmirroring": "Screen Mirroring", "siri": "Siri", "spotlight": "Spotlight",
                     "user": "Fast User Switching", "textinput": "Input menu (keyboard layout)", "timemachine": "Time Machine", "vpn": "VPN",
                     "keyboardbrightness": "Keyboard Brightness", "accessibility": "Accessibility Shortcuts", "stagemanager": "Stage Manager", "hearing": "Hearing"]
        return names[key.lowercased()] ?? key.prefix(1).uppercased() + key.dropFirst()
    }

    /// Several icons can say "Control Center" (its modules — Sound, Bluetooth, Now Playing — share its identifier): only
    /// the right-most is Control Center itself; the others are named as its modules, so Spark never points at the wrong one.
    static func nameControlCenter(_ elements: [[String: Any]]) -> [[String: Any]] {
        let centers = elements.indices.filter { elements[$0]["role"] as? String == "menuextra" && elements[$0]["name"] as? String == "Control Center" }
        let x = { (i: Int) -> Double in (elements[i]["x"] as? NSNumber)?.doubleValue ?? 0 } // stored as CGFloat: read through NSNumber
        guard centers.count > 1, let real = centers.max(by: { x($0) < x($1) }) else { return elements }
        var out = elements
        for i in centers where i != real { out[i]["name"] = "Control Center module (Sound, Bluetooth or Now Playing)" }
        return out
    }

    private static func element(_ el: AXUIElement, _ key: String) -> AXUIElement? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, key as CFString, &v) == .success, let v else { return nil }
        return (v as! AXUIElement)
    }

    private static func string(_ el: AXUIElement, _ key: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, key as CFString, &v) == .success else { return nil }
        return v as? String
    }
    private static func frame(_ el: AXUIElement) -> CGRect? {
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &size) == .success else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pos as! AXValue, .cgPoint, &p); AXValueGetValue(size as! AXValue, .cgSize, &s)
        guard s.width > 1, s.height > 1 else { return nil }
        return CGRect(origin: p, size: s)
    }
}

/// The text you've selected in the app in front, read through macOS accessibility — no keystrokes, no clipboard.
@MainActor
enum Selection {
    static func read() -> (text: String, app: String)? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier,
              !SparkHands.offLimits.contains(app.bundleIdentifier ?? "") else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let el = focused else { return nil }
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el as! AXUIElement, kAXSelectedTextAttribute as CFString, &selected) == .success,
              let text = (selected as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return (String(text.prefix(8000)), app.localizedName ?? "")
    }
}

import EventKit
/// Today's calendar, read on this Mac with EventKit — only titles and times, only after you allow it.
@MainActor
enum DayCalendar {
    private static let store = EKEventStore()
    static var authorized: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    static func request(_ done: @escaping (Bool) -> Void) {
        store.requestFullAccessToEvents { granted, _ in Task { @MainActor in done(granted) } }
    }
    static func today() -> [[String: Any]] {
        guard authorized else { return [] }
        let start = Calendar.current.startOfDay(for: Date()), end = Calendar.current.date(byAdding: .day, value: 1, to: start)!
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        return events.filter { $0.status != .canceled }.sorted { $0.startDate < $1.startDate }.prefix(30).map { e in
            ["title": e.title ?? "Busy", "start": e.startDate.timeIntervalSince1970 * 1000, "end": e.endDate.timeIntervalSince1970 * 1000, "allDay": e.isAllDay]
        }
    }
}
