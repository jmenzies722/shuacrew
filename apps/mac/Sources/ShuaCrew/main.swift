import AppKit

/// ShuaCrew: Shua in the notch. No windows, no Dock icon: the notch is the whole app.
/// It runs the action server (screen, clicks, keys), starts the brain as its child, and shows the notch and the
/// lock-screen card.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let actions = ActionServer()
    private var brain: Brain!
    private var notch: NotchController!
    private var lock: LockScreen!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Log.line("ShuaCrew \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "dev") starting")
        Task {
            do {
                let port = try await actions.start()
                Log.line("action server on \(port)")
            } catch {
                Log.line("action server failed: \(error.localizedDescription)")
            }
            brain = Brain(actPort: actions.port, actToken: actions.token)
            brain.start()
            notch = NotchController(brain: brain, actions: actions)
            notch.start()
            lock = LockScreen(notch: notch.model)
            lock.start()
            let checking = ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] != nil
            if !checking, UserDefaults.standard.object(forKey: "shua.setupAsked") == nil {
                UserDefaults.standard.set(true, forKey: "shua.setupAsked")
                NotchController.setUpPermissions()
            }
            // SHUACREW_NOTCH_SNAPSHOT=/path.png: show each notch state, save real screenshots of it, then carry on.
            if let path = ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] { await Snapshots.run(notch, to: path) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { brain?.stop() }

    // shuacrew://ask?q=… from Shortcuts, Raycast, a bookmark.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "shuacrew" {
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
            if url.host == "ask", let q, !q.isEmpty { notch?.ask(q, spoken: false) }
            else if url.host == "talk" { notch?.talk() }
            else { notch?.openPanel() }
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
