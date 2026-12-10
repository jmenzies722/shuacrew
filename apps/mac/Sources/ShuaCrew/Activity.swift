import AppKit

/// What you've been doing lately: which app and window were in front, and for how long, over the last 30 minutes.
/// Kept in memory only (never written to disk) and sent with each question so Shua already has the context.
@MainActor
final class Activity {
    static let shared = Activity()
    static var enabled: Bool { UserDefaults.standard.object(forKey: "shua.watch") as? Bool ?? true }

    private struct Entry { var app: String; var window: String; var start: Date; var end: Date }
    private var entries: [Entry] = []
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in Task { @MainActor in Activity.shared.sample() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in Activity.shared.sample() }
        }
    }

    private func sample() {
        guard Self.enabled, let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier, let name = front.localizedName else { return }
        let title = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]])?
            .first { ($0[kCGWindowOwnerPID as String] as? pid_t) == front.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0 }?[kCGWindowName as String] as? String ?? ""
        // Day-job windows stay out: work and personal are kept apart.
        if title.localizedCaseInsensitiveContains("nectar") { return }
        let now = Date()
        if var last = entries.last, last.app == name, last.window == title {
            last.end = now
            entries[entries.count - 1] = last
        } else {
            entries.append(Entry(app: name, window: String(title.prefix(90)), start: now, end: now))
        }
        entries.removeAll { now.timeIntervalSince($0.end) > 30 * 60 }
    }

    /// "10:02 Xcode — NotchViews.swift (6 min) · 10:08 Safari — Swift docs (2 min) …", newest last.
    /// What you spent the most time in during the last stretch before now (for "pick up where you left off").
    func lastWork() -> (app: String, window: String, minutes: Int)? {
        guard Self.enabled, let top = entries.suffix(8).max(by: { $0.end.timeIntervalSince($0.start) < $1.end.timeIntervalSince($1.start) }) else { return nil }
        return (top.app, top.window, Int(top.end.timeIntervalSince(top.start) / 60))
    }

    func summary() -> String {
        guard Self.enabled else { return "" }
        sample()
        let clock = DateFormatter(); clock.dateFormat = "HH:mm"
        return entries.suffix(12).map { e in
            let minutes = Int(e.end.timeIntervalSince(e.start) / 60)
            return "\(clock.string(from: e.start)) \(e.app)\(e.window.isEmpty ? "" : " — \(e.window)")\(minutes > 0 ? " (\(minutes) min)" : "")"
        }.joined(separator: " · ")
    }
}
