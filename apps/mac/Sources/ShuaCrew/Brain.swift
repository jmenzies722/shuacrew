import AppKit

/// Shua's brain, run as this app's child: a Node process holding one warm Claude conversation (apps/brain).
/// As our child it gets this app's privacy permissions, so its AppleScript, Shortcuts and shell commands work
/// under "ShuaCrew" in System Settings, and it quits when we quit.
@MainActor
final class Brain {
    enum Event {
        case delta(String)
        case tool(name: String, label: String)
        case step
        /// Research as it happens: a web search ("search") or a page being read ("page").
        case source(kind: String, value: String)
        /// A tool call finished: how long it took.
        case timing(name: String, ms: Int, ok: Bool)
        case confirm(id: String, reason: String, detail: String)
        /// The plan for a longer job, shown before it starts.
        case plan(id: String, title: String, steps: [String])
        /// A second model's read of the action on the confirm card.
        case opinion(id: String, risk: String, note: String)
        /// A rule Shua took from a "no".
        case lesson(String)
        /// Auto mode's pick for this ask: quick, work or deep, and the model answering.
        case route(tier: String, model: String)
        case done(ms: Int?, ttft: Int?)
        case error(String)
    }

    private let token = UUID().uuidString
    private var process: Process?
    private(set) var port: UInt16 = 0
    private(set) var ready = false
    private var restarts = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private let actURL: String
    private let actToken: String
    private var current: Task<Void, Never>?
    private var stopping = false

    init(actPort: UInt16, actToken: String) {
        actURL = "http://127.0.0.1:\(actPort)"
        self.actToken = actToken
    }

    /// Where the brain lives: inside the installed app, or SHUA_BRAIN_DIR while developing.
    private static var directory: URL? {
        if let dev = ProcessInfo.processInfo.environment["SHUA_BRAIN_DIR"] { return URL(fileURLWithPath: dev) }
        return Bundle.main.resourceURL?.appendingPathComponent("brain")
    }

    private static var node: String {
        if let pinned = try? String(contentsOf: directory!.appendingPathComponent(".node-path"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           FileManager.default.isExecutableFile(atPath: pinned) { return pinned }
        for candidate in ["/opt/homebrew/bin/node", "/usr/local/bin/node", NSHomeDirectory() + "/.volta/bin/node"] where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return "/usr/bin/env"
    }

    func start() {
        guard process == nil, let dir = Self.directory else { return }
        let p = Process()
        let node = Self.node
        p.executableURL = URL(fileURLWithPath: node)
        p.arguments = (node == "/usr/bin/env" ? ["node"] : []) + [dir.appendingPathComponent("src/main.ts").path]
        p.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["SHUA_PORT"] = "0"
        env["SHUA_TOKEN"] = token
        env["SHUA_ACT_URL"] = actURL
        env["SHUA_ACT_TOKEN"] = actToken
        env["SHUA_APP_PID"] = String(ProcessInfo.processInfo.processIdentifier)
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" + NSHomeDirectory() + "/.local/bin"
        env["SHUA_TEXTS"] = (UserDefaults.standard.object(forKey: "shua.texts") as? Bool ?? true) ? "1" : "0"
        env["SHUA_AUTO_LEARN"] = (UserDefaults.standard.object(forKey: "shua.autoLearn") as? Bool ?? true) ? "1" : "0"
        env["SHUA_PERSONALITY"] = UserDefaults.standard.string(forKey: "shua.personality") ?? "balanced"
        env["SHUA_SECOND_OPINION"] = (UserDefaults.standard.object(forKey: "shua.secondOpinion") as? Bool ?? true) ? "1" : "0"
        let chosen = UserDefaults.standard.string(forKey: "shua.model") ?? Prefs.Brain.auto.rawValue
        if chosen == Prefs.Brain.auto.rawValue {
            // Auto: real work and deep asks on Opus (deep at high effort), simple ones on Sonnet.
            env["SHUA_MODEL"] = Prefs.Brain.opus.rawValue
            env["SHUA_FAST_MODEL"] = Prefs.Brain.sonnet.rawValue
            env["SHUA_DEEP_MODEL"] = Prefs.Brain.opus.rawValue
        } else if !chosen.isEmpty { env["SHUA_MODEL"] = chosen }
        if let model = UserDefaults.standard.string(forKey: "shua.taskModel"), !model.isEmpty { env["SHUA_TASK_MODEL"] = model }
        if let effort = UserDefaults.standard.string(forKey: "shua.effort"), ["low", "medium", "high"].contains(effort) { env["SHUA_EFFORT"] = effort }
        env["SHUA_AUTO"] = chosen == Prefs.Brain.auto.rawValue || (UserDefaults.standard.object(forKey: "shua.auto") as? Bool ?? true) ? "1" : "0"
        if chosen != Prefs.Brain.auto.rawValue {
            if let deep = UserDefaults.standard.string(forKey: "shua.deepModel"), !deep.isEmpty { env["SHUA_DEEP_MODEL"] = deep }
            if let fast = UserDefaults.standard.string(forKey: "shua.fastModel"), !fast.isEmpty { env["SHUA_FAST_MODEL"] = fast }
        }
        env["SHUA_OTHER_ACCOUNTS"] = (UserDefaults.standard.object(forKey: "shua.otherAccounts") as? Bool ?? true) ? "1" : "0"
        // Test runs don't go looking through the other accounts unless told to.
        if env["SHUACREW_NOTCH_SNAPSHOT"] != nil, env["SHUA_ACCOUNT_PROBE"] == nil { env["SHUA_ACCOUNT_PROBE"] = "0" }
        if Accounts.useBackup, !Accounts.backups.isEmpty {
            env["SHUA_CLAUDE_BACKUP_DIR"] = Accounts.backups[0].dir
            env["SHUA_CLAUDE_BACKUP_DIRS"] = Accounts.backups.map(\.dir).joined(separator: ":")
        }
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        let logURL = Log.dir.appendingPathComponent("brain.log")
        try? FileManager.default.createDirectory(at: Log.dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL.path) { FileManager.default.createFile(atPath: logURL.path, contents: nil) }
        let logHandle = try? FileHandle(forWritingTo: logURL)
        logHandle?.seekToEndOfFile()
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            logHandle?.write(data)
            guard let text = String(data: data, encoding: .utf8) else { return }
            for line in text.split(separator: "\n") where line.hasPrefix("READY ") {
                let port = UInt16(line.dropFirst(6).trimmingCharacters(in: .whitespaces)) ?? 0
                Task { @MainActor in self?.becameReady(port) }
            }
        }
        p.terminationHandler = { [weak self] proc in
            Task { @MainActor in self?.ended(status: proc.terminationStatus) }
        }
        do {
            try p.run()
            process = p
            Log.line("brain starting: \(node) \(dir.path)")
        } catch {
            Log.line("brain failed to start: \(error.localizedDescription)")
        }
    }

    private func becameReady(_ port: UInt16) {
        self.port = port
        ready = true
        restarts = 0
        Log.line("brain ready on \(port)")
        waiting.forEach { $0.resume() }
        waiting.removeAll()
    }

    private func ended(status: Int32) {
        Log.line("brain exited (\(status))")
        process = nil
        ready = false
        guard !stopping else { return }
        restarts += 1
        let delay = min(30.0, pow(2.0, Double(restarts)))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.start() }
    }

    func stop() { stopping = true; process?.terminate() }

    /// Start again on the model now chosen in Settings (the old process exits, and comes back on the new one).
    func restart() { restarts = 0; process?.terminate() }

    private func untilReady() async {
        if ready { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func request(_ path: String, _ body: [String: Any]) -> URLRequest {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.setValue(token, forHTTPHeaderField: "x-shua-token")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        r.timeoutInterval = 600
        return r
    }

    /// Ask Shua. Events arrive on the main actor as they stream; a new ask cancels the one before it.
    func ask(_ text: String, image: String? = nil, voice: Bool = false, locked: Bool = false, recent: String = "", selection: String = "", files: [String] = [], steering: String? = nil, onEvent: @escaping @MainActor (Event) -> Void) {
        current?.cancel()
        let front = NSWorkspace.shared.frontmostApplication
        var body: [String: Any] = ["text": text, "voice": voice]
        if let steering { body["steer"] = steering }
        if Guide.on && !locked { body["guide"] = true }
        if locked {
            body["locked"] = true // no screen, no front app: Shua answers, searches, and runs music and volume only
        } else {
            if let front, front.bundleIdentifier != Bundle.main.bundleIdentifier { body["app"] = front.localizedName ?? "" }
            if let image { body["image"] = image }
            if !recent.isEmpty { body["recent"] = recent }
            if !selection.isEmpty { body["selection"] = selection }
            if !files.isEmpty { body["files"] = files }
        }
        current = Task { [weak self] in
            guard let self else { return }
            await self.untilReady()
            do {
                let (bytes, response) = try await URLSession.shared.bytes(for: self.request("/ask", body))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { onEvent(.error("Shua's brain answered \((response as? HTTPURLResponse)?.statusCode ?? 0).")); return }
                for try await line in bytes.lines {
                    if Task.isCancelled { return }
                    guard line.hasPrefix("data: "), let data = line.dropFirst(6).data(using: .utf8),
                          let e = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let type = e["type"] as? String else { continue }
                    switch type {
                    case "delta": onEvent(.delta(e["text"] as? String ?? ""))
                    case "tool": onEvent(.tool(name: e["name"] as? String ?? "", label: e["label"] as? String ?? "Working"))
                    case "step": onEvent(.step)
                    case "source": onEvent(.source(kind: e["kind"] as? String ?? "", value: e["value"] as? String ?? ""))
                    case "timing": onEvent(.timing(name: e["name"] as? String ?? "", ms: e["ms"] as? Int ?? 0, ok: e["ok"] as? Bool ?? true))
                    case "confirm": onEvent(.confirm(id: e["id"] as? String ?? "", reason: e["reason"] as? String ?? "", detail: e["detail"] as? String ?? ""))
                    case "plan": onEvent(.plan(id: e["id"] as? String ?? "", title: e["title"] as? String ?? "", steps: e["steps"] as? [String] ?? []))
                    case "opinion": onEvent(.opinion(id: e["id"] as? String ?? "", risk: e["risk"] as? String ?? "low", note: e["note"] as? String ?? ""))
                    case "lesson": onEvent(.lesson(e["say"] as? String ?? e["rule"] as? String ?? ""))
                    case "route": onEvent(.route(tier: e["tier"] as? String ?? "work", model: e["model"] as? String ?? ""))
                    case "done": onEvent(.done(ms: e["ms"] as? Int, ttft: e["ttft"] as? Int))
                    case "error": onEvent(.error(e["message"] as? String ?? "Something went wrong."))
                    default: break
                    }
                }
            } catch {
                if !Task.isCancelled { onEvent(.error("Lost Shua's brain: \(error.localizedDescription)")) }
            }
        }
    }

    func confirm(_ id: String, _ ok: Bool) {
        Task { _ = try? await URLSession.shared.data(for: request("/confirm", ["id": id, "ok": ok])) }
    }

    /// Your answer to a plan: the steps to do, in your order, or nil to stop it.
    func plan(_ id: String, steps: [String]?) {
        let body: [String: Any] = steps.map { ["id": id, "steps": $0] } ?? ["id": id, "stop": true]
        Task { _ = try? await URLSession.shared.data(for: request("/plan", body)) }
    }

    /// The Mac has been locked a while: at night, with jobs queued, the overnight shift starts (the brain decides).
    func guest(_ on: Bool) {
        guard ready else { return }
        Task { _ = try? await URLSession.shared.data(for: request("/guest", ["on": on])) }
    }

    func night(locked: Bool) {
        guard ready else { return }
        Task { _ = try? await URLSession.shared.data(for: request("/night", ["locked": locked])) }
    }

    /// Last night's sheet, if there is one you haven't seen.
    func nightSheet() async -> [String: Any]? {
        guard ready else { return nil }
        var r = request("/night", [:]); r.httpMethod = "GET"; r.httpBody = nil; r.timeoutInterval = 5
        guard let (data, _) = try? await URLSession.shared.data(for: r), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return o["sheet"] as? [String: Any]
    }

    /// The fast judge: are the words heard so far a finished request? "done", "more" or nil (no answer in time).
    func decide(complete words: String) async -> String? {
        guard ready else { return nil }
        var r = request("/decide", ["kind": "complete", "text": words]); r.timeoutInterval = 2
        guard let (data, _) = try? await URLSession.shared.data(for: r), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answer = o["answer"] as? String, answer != "unknown" else { return nil }
        if let by = o["by"] as? String, let ms = o["ms"] as? Int { Log.line("voice: judged \(answer) by \(by) in \(ms) ms") }
        return answer
    }

    func nightShown() { Task { _ = try? await URLSession.shared.data(for: request("/night/shown", [:])) } }

    func interrupt() {
        current?.cancel()
        Task { _ = try? await URLSession.shared.data(for: request("/stop", [:])) }
    }

    func reset() {
        current?.cancel()
        Task { _ = try? await URLSession.shared.data(for: request("/reset", [:])) }
    }
}
