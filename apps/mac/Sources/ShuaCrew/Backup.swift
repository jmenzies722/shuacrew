import Foundation

/// Backs up ~/.shuacrew to iCloud Drive once a day, encrypted (scripts/backup.sh, bundled in Resources).
/// It runs from the app rather than launchd because macOS lets a plain launchd job create files in iCloud Drive but
/// not list or delete them, so old backups could never be pruned. Run as ShuaCrew's child, the script uses the app's
/// own iCloud Drive access (macOS asks once).
@MainActor
final class Backup {
    static let shared = Backup()
    private var timer: Timer?
    private var running = false
    private let lastKey = "shua.backup.last"
    private let every: TimeInterval = 20 * 3600

    func start() {
        guard ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil,
              Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        // A few minutes after launch, then hourly: a backup runs when the last one is 20 h old.
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self] in self?.tick() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in Task { @MainActor in Backup.shared.tick() } }
    }

    var last: Date? { UserDefaults.standard.object(forKey: lastKey) as? Date }

    private func tick() {
        if running { return }
        if let last, Date().timeIntervalSince(last) < every { return }
        run()
    }

    func run() {
        guard !running, let script = Bundle.main.url(forResource: "backup", withExtension: "sh") else { return }
        running = true
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = [script.path]
        task.qualityOfService = .background
        task.terminationHandler = { p in
            let ok = p.terminationStatus == 0
            Task { @MainActor in
                Backup.shared.running = false
                if ok { UserDefaults.standard.set(Date(), forKey: Backup.shared.lastKey) }
                Log.line("backup \(ok ? "done" : "failed (exit \(p.terminationStatus)), see ~/.shuacrew/backup.log")")
            }
        }
        do { try task.run() } catch { running = false; Log.line("backup could not start: \(error.localizedDescription)") }
    }
}
