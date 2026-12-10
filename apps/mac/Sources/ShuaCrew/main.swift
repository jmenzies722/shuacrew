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

    /// Opening ShuaCrew again (Spotlight, Finder, the Dock) brings up its window: Home, Chats and every setting.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindow.shared.show(.home)
        return false
    }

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
            Backup.shared.start()
            let checking = ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] != nil
            if !checking, UserDefaults.standard.object(forKey: "shua.setupAsked") == nil {
                UserDefaults.standard.set(true, forKey: "shua.setupAsked")
                NotchController.setUpPermissions()
            }
            // SHUACREW_NOTCH_SNAPSHOT=/path.png: show each notch state, save real screenshots of it, then carry on.
            if let bench = ProcessInfo.processInfo.environment["SHUACREW_BENCH"] { await Bench.run(notch, to: bench) }
            else if let frames = ProcessInfo.processInfo.environment["SHUACREW_FRAMES"] { await FrameMeter.run(notch, to: frames) }
            else if let path = ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] { await Snapshots.run(notch, to: path) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) { brain?.stop(); Whisper.shared.stop(); CleanScreen.shared.stop() }

    // shuacrew://ask?q=… from Shortcuts, Raycast, a bookmark.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "shuacrew" {
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
            if url.host == "ask", let q, !q.isEmpty { notch?.ask(q, spoken: false) }
            else if url.host == "talk" { notch?.talk() }
            // shuacrew://dock?profile=Coding: a Focus automation in Shortcuts can switch the Dock with your Focus.
            else if url.host == "dock", let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "profile" })?.value {
                Log.line("link: dock → \(DockControl.perform(["op": "apply_profile", "name": name]).message)")
            }
            // shuacrew://focus?name=Work (or shuacrew://focus with no name for off): from a Shortcuts Focus automation.
            // shuacrew://scorecard?tasks=1,2,5: run the automated scorecard tasks (results in ~/.shuacrew/scorecard).
            else if url.host == "scorecard", let notch {
                let list = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "tasks" })?.value
                Scorecard.shared.run(notch, only: list.map { Set($0.split(separator: ",").compactMap { Int($0) }) })
            }
            else if url.host == "focus" { FocusWatch.shared.set(name: URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "name" })?.value) }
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
