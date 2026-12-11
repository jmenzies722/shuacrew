import ShuaCrewCore
import AppKit
import Network
import ScreenCaptureKit

/// The brain's hands. A tiny HTTP server on 127.0.0.1 (random port, secret token) that the brain calls for what only
/// this app may do: see the screen (Screen Recording) and click, type and press keys (Accessibility).
@MainActor
final class ActionServer {
    let token = UUID().uuidString
    private(set) var port: UInt16 = 0
    private var listener: NWListener?
    /// Windows of ours to leave out of screenshots (the notch, the lock-screen card).
    var ownWindows: () -> [Int] = { [] }
    /// Told when the camera turns on and off, so the notch can show it.
    var onCamera: @MainActor (Bool) -> Void = { _ in }
    /// Starts or cancels the notch timer; returns what to tell Shua.
    var onTimer: @MainActor (Double, String?) -> String = { _, _ in "" }
    /// Puts a card Shua drew on the current answer; returns what to tell Shua.
    var onShow: @MainActor (AnswerCard) -> String = { _ in "" }
    /// Shua speaking first: a background task finished, or something worth a nudge.
    var onNotify: @MainActor (String, String?) -> Void = { _, _ in }
    var onRemind: @MainActor (String, Date) -> String = { _, _ in "" }
    /// A background task's live step (nil step = finished).
    var onTaskProgress: @MainActor (String, String, String?) -> Void = { _, _, _ in }
    /// Shua's place in a task it planned: step n of total, and what it's doing now.
    var onProgress: @MainActor (Int, Int?, String?) -> Void = { _, _, _ in }
    /// The end-of-job check: ok, what Shua saw, the step that didn't take.
    var onCheck: @MainActor (Bool, String, String) -> Void = { _, _, _ in }
    /// A Live Activity from the brain: shown/updated, or ended (nil).
    var onLive: @MainActor (String, LiveActivity?) -> Void = { _, _ in }
    /// What the last look saw, so x/y in its screenshot can be turned back into a place on screen.
    private var lastLook: (screen: NSScreen, width: Double, height: Double)?

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: params)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.serve(connection) }
        }
        return try await withCheckedThrowingContinuation { done in
            var resumed = false
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard !resumed else { return }
                    switch state {
                    case .ready:
                        resumed = true
                        self?.port = listener.port?.rawValue ?? 0
                        done.resume(returning: listener.port?.rawValue ?? 0)
                    case .failed(let error):
                        resumed = true
                        done.resume(throwing: error)
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
        }
    }

    // MARK: HTTP, just enough of it

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .main)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self else { return }
                var buffer = buffer
                if let data { buffer.append(data) }
                if let request = Self.parse(buffer) {
                    let reply = await self.handle(request)
                    self.respond(connection, reply.status, reply.body)
                } else if complete || error != nil || buffer.count > 8 << 20 {
                    connection.cancel()
                } else {
                    self.receive(connection, buffer: buffer)
                }
            }
        }
    }

    private struct Request { let method: String; let path: String; let headers: [String: String]; let body: Data }

    private static func parse(_ data: Data) -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[end.upperBound...]
        guard body.count >= length else { return nil }
        return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: Data(body.prefix(length)))
    }

    private func respond(_ connection: NWConnection, _ status: Int, _ body: [String: Any]) {
        let json = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        var out = Data("HTTP/1.1 \(status) OK\r\nContent-Type: application/json\r\nContent-Length: \(json.count)\r\nConnection: close\r\n\r\n".utf8)
        out.append(json)
        connection.send(content: out, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func handle(_ request: Request) async -> (status: Int, body: [String: Any]) {
        guard request.headers["x-shua-token"] == token else { return (401, ["ok": false, "message": "unauthorized"]) }
        guard request.method == "POST", request.path == "/act",
              let json = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
              let name = json["name"] as? String else { return (404, ["ok": false, "message": "unknown"]) }
        let args = json["args"] as? [String: Any] ?? [:]
        let result = await act(name, args)
        Log.line("act \(name) → \(result["ok"] as? Bool == false ? "failed: \(result["message"] ?? "")" : "ok")")
        return (200, result)
    }

    // MARK: actions

    /// An ISO 8601 time, with or without a zone (no zone means this Mac's).
    static func date(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
            f.formatOptions = options
            if let d = f.date(from: iso) { return d }
        }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm"] {
            local.dateFormat = format
            if let d = local.date(from: iso) { return d }
        }
        return nil
    }

    func act(_ name: String, _ a: [String: Any]) async -> [String: Any] {
        switch name {
        case "look": return await look(summary: a["summary"] as? Bool ?? true)
        case "show":
            guard let card = AnswerCard(a) else { return ["ok": false, "message": "A card needs a kind."] }
            return ["ok": true, "message": onShow(card)]
        case "timer":
            let seconds = (a["seconds"] as? Double) ?? Double(a["seconds"] as? Int ?? 0)
            return ["ok": true, "message": onTimer(seconds, a["label"] as? String)]
        case "camera":
            onCamera(true)
            defer { onCamera(false) }
            do { return ["ok": true, "image": try await Camera.snap(), "summary": "A photo from the Mac's camera, just now."] }
            catch { return ["ok": false, "message": "\(error)"] }
        case "notify":
            onNotify(a["text"] as? String ?? "", a["detail"] as? String)
            return ["ok": true, "message": "Shown."]
        case "remind":
            let text = (a["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return ["ok": false, "message": "A reminder needs text."] }
            let at: Date
            if let m = (a["in_minutes"] as? Double) ?? (a["in_minutes"] as? Int).map(Double.init) { at = Date().addingTimeInterval(max(0, m) * 60) }
            else if let iso = a["at"] as? String, let d = Self.date(iso) { at = d }
            else { return ["ok": false, "message": "Say when: at (ISO time) or in_minutes."] }
            return ["ok": true, "message": onRemind(text, at)]
        case "location":
            let r = await Location.shared.describe()
            return ["ok": r.ok, "message": r.message]
        case _ where ["click", "type", "key", "scroll"].contains(name) && GhostHands.shared.refusing:
            return ["ok": false, "message": "The owner just took back control of the mouse and keyboard. Stop using your hands; say in one sentence where you got to and ask whether to carry on."]
        case "click": return await click(a)
        case "hands": // the brain is about to click or type some other way (AppleScript)
            await GhostHands.shared.clearTheWay()
            return ["ok": true, "message": "Clear."]
        case "type":
            await focus()
            let app = SparkHands.target
            let r = await GhostHands.shared.act(at: Self.caret(), "Typing") { SparkHands.act(["type": "type", "text": a["text"] ?? ""], screen: screen) }
            if r.ok, let app, let bundle = app.bundleIdentifier { UndoLog.shared.record(.typed(bundle: bundle, name: app.localizedName ?? "the app"), "typed in \(app.localizedName ?? "the app")") }
            return ["ok": r.ok, "message": r.message]
        case "paste_prompt":
            return await PromptPaste.paste(a["text"] as? String ?? "")
        case "key":
            await focus()
            let keys = a["keys"] as? String ?? ""
            let r = await GhostHands.shared.act(at: nil, keys) { SparkHands.act(["type": "key", "keys": keys], screen: screen) }
            return ["ok": r.ok, "message": r.message]
        case "scroll":
            let lines = Double(a["amount"] as? Double ?? 5)
            let direction = a["direction"] as? String ?? "down"
            let wheel = Int32(max(1, min(30, lines))) * (direction == "up" || direction == "left" ? 1 : -1)
            let horizontal = direction == "left" || direction == "right"
            let here = CGEvent(source: nil)?.location
            await GhostHands.shared.act(at: here, "Scrolling \(direction)") {
                CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: horizontal ? 0 : wheel, wheel2: horizontal ? wheel : 0, wheel3: 0)?.post(tap: .cghidEventTap)
            }
            return ["ok": true, "message": "Scrolled \(direction)"]
        case "undo":
            return ["ok": true, "message": await UndoLog.shared.undo()]
        case "files":
            let paths = (a["paths"] as? [String]) ?? []
            let r = await FileWorks.run(a["op"] as? String ?? "", paths)
            return ["ok": r.ok, "message": r.message + (r.outputs.isEmpty ? "" : "\nNew files: " + r.outputs.joined(separator: ", "))]
        case "dock":
            let r = DockControl.perform(a)
            // Only report a change once the Dock really shows it.
            if r.ok, !(await DockControl.confirmLastWrite()) {
                return ["ok": false, "message": "I changed the Dock's settings, but the Dock didn't take the change. Say it didn't work; don't claim it's done."]
            }
            return ["ok": r.ok, "message": r.message]
        case "rewind":
            let minutes = (a["minutes"] as? Double) ?? (a["minutes"] as? Int).map(Double.init)
            return ["ok": true, "message": ScreenRewind.shared.answer(query: a["query"] as? String ?? "", minutes: minutes)]
        case "app":
            let r = SettingsWindow.shared.place(page: (a["page"] as? String).flatMap(SettingsPage.init(rawValue:)), where: a["place"] as? String ?? "")
            return ["ok": r.ok, "message": r.message]
        case "desk":
            let r = Desk.perform(a)
            return ["ok": r.ok, "message": r.message]
        case "live":
            let id = "brain:" + ((a["id"] as? String) ?? (a["title"] as? String) ?? "activity").lowercased()
            if (a["op"] as? String) == "end" { onLive(id, nil); return ["ok": true, "message": "Ended."] }
            let progress = (a["progress"] as? Double) ?? (a["progress"] as? Int).map(Double.init)
            let activity = LiveActivity(id: id, symbol: (a["symbol"] as? String) ?? "dot.radiowaves.left.and.right",
                                        title: (a["title"] as? String) ?? "Live", detail: (a["detail"] as? String) ?? "",
                                        short: String(((a["short"] as? String) ?? "").prefix(7)), progress: progress.map { min(1, max(0, $0)) },
                                        tint: .named(a["tint"] as? String), finished: (a["finished"] as? Bool) ?? false)
            onLive(id, activity)
            return ["ok": true, "message": "Showing it in the notch's ears."]
        case "clipboard":
            return ["ok": true, "message": ClipHistory.enabled ? ClipHistory.shared.summary() : "Clipboard history is turned off in Settings."]
        case "progress":
            let step = (a["step"] as? Int) ?? Int(a["step"] as? Double ?? 1)
            let total = (a["total"] as? Int) ?? (a["total"] as? Double).map { Int($0) }
            onProgress(max(1, step), total, a["label"] as? String)
            GhostHands.shared.progress(step: max(1, step), total: total)
            return ["ok": true, "message": "Showing step \(step)\(total.map { " of \($0)" } ?? "")."]
        case "check":
            let ok = (a["ok"] as? Bool) ?? false
            onCheck(ok, a["saw"] as? String ?? "", a["missed"] as? String ?? "")
            return ["ok": true, "message": ok ? "Shown as checked." : "Shown as not finished. Say plainly which step didn't take."]
        case "soundtrack":
            return await Soundtrack.shared.perform(a)
        case "teach":
            return Teach.shared.perform(a)
        case "task_progress":
            guard let id = a["id"] as? String else { return ["ok": false, "message": "No task."] }
            onTaskProgress(id, a["title"] as? String ?? "Task", (a["done"] as? Bool) == true ? nil : (a["step"] as? String ?? "Working"))
            return ["ok": true, "message": "Shown."]
        case "point":
            let say = (a["say"] as? String) ?? (a["label"] as? String) ?? "Here"
            if let label = (a["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty, a["x"] == nil {
                guard AXIsProcessTrusted() else { return ["ok": false, "message": "Shua needs Accessibility access to find things on screen."] }
                guard let found = SparkPress.find(label) else { return ["ok": false, "message": "Couldn't find “\(label)” on screen. Look first, then point by x/y."] }
                await GhostHands.shared.point(at: found.center, say)
                return ["ok": true, "message": "Pointing at “\(found.name)”. Nothing was clicked."]
            }
            guard let x = a["x"] as? Double, let y = a["y"] as? Double, let look = lastLook else { return ["ok": false, "message": "Give a label, or x and y from your last look."] }
            await GhostHands.shared.point(at: SparkHands.eventPoint(x: x / look.width, y: y / look.height, on: look.screen), say)
            return ["ok": true, "message": "Pointing there. Nothing was clicked."]
        case "undo_push":
            // The brain backed up a file before writing it: "undo that" can put it back.
            guard let path = a["path"] as? String, path.hasPrefix(NSHomeDirectory() + "/") || path.hasPrefix("/tmp/") || path.hasPrefix("/private/") else { return ["ok": false, "message": "No path."] }
            let backup = a["backup"] as? String
            if let backup, !backup.hasPrefix(UndoLog.folder + "/") { return ["ok": false, "message": "Backups live in ~/.shuacrew/undo."] }
            UndoLog.shared.record(.file(path: path, backup: backup), "\(backup == nil ? "created" : "changed") \((path as NSString).lastPathComponent)")
            return ["ok": true, "message": "Noted."]
        case "media":
            var m: [String: Any] = ["command": Self.mediaCommand(a["action"] as? String ?? "toggle", hasQuery: a["query"] != nil)]
            if let q = a["query"] { m["query"] = q }
            if let v = a["value"] as? Double { m["level"] = v; m["position"] = v }
            if (a["action"] as? String) == "now_playing" {
                guard let now = SparkHands.nowPlaying() else { return ["ok": true, "message": "Nothing is playing."] }
                return ["ok": true, "message": "\(now["playing"] as? Bool == true ? "Playing" : "Paused"): \(now["title"] ?? "") by \(now["artist"] ?? "") (\(now["app"] ?? ""))"]
            }
            let volumeBefore = (m["command"] as? String ?? "").hasPrefix("volume") ? UndoLog.currentVolume() : nil
            let r = await Task.detached { SparkHands.media(m) }.value
            if r.ok, let volumeBefore { UndoLog.shared.record(.volume(previous: volumeBefore), "changed the volume") }
            return ["ok": r.ok, "message": r.message]
        case "system":
            var s: [String: Any] = ["what": a["action"] ?? ""]
            if let v = a["value"] as? String { s["on"] = ["on", "true", "yes", "1"].contains(v.lowercased()) }
            if let v = a["value"] as? Double { s["level"] = Int(v.rounded()); s["on"] = v != 0 }
            let what = s["what"] as? String ?? ""
            let volumeBefore = what.hasPrefix("volume") && (what != "volume" || s["level"] != nil) ? UndoLog.currentVolume() : nil
            let darkBefore = what == "dark_mode" ? UndoLog.darkModeOn : nil
            let r = SparkHands.system(s)
            if r.ok, let volumeBefore { UndoLog.shared.record(.volume(previous: volumeBefore), "changed the volume") }
            if r.ok, let darkBefore { UndoLog.shared.record(.darkMode(previous: darkBefore), "switched the appearance") }
            return ["ok": r.ok, "message": r.message]
        default:
            return ["ok": false, "message": "Unknown action \(name)."]
        }
    }

    private static func mediaCommand(_ action: String, hasQuery: Bool) -> String {
        switch action.lowercased() {
        case "play": return hasQuery ? "play_query" : "play"
        case "play_song", "play_artist", "play_album", "search": return "play_query"
        case "playpause", "toggle": return "toggle"
        case "skip", "next_track": return "next"
        case "back", "previous_track": return "previous"
        case "volume": return "volume"
        default: return action.lowercased()
        }
    }

    /// The screen being worked on: the one with the window you're using.
    private var screen: NSScreen {
        if let app = SparkHands.target, let frame = Self.frontWindowFrame(pid: app.processIdentifier),
           let hit = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) { return hit }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    private static func frontWindowFrame(pid: pid_t) -> NSRect? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let w = list.first(where: { ($0[kCGWindowOwnerPID as String] as? Int).map(Int32.init) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }),
              let b = w[kCGWindowBounds as String] as? [String: Double] else { return nil }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: b["X"] ?? 0, y: mainHeight - (b["Y"] ?? 0) - (b["Height"] ?? 0), width: b["Width"] ?? 0, height: b["Height"] ?? 0)
    }

    private func focus() async {
        await withCheckedContinuation { done in SparkHands.focusTarget { done.resume() } }
    }

    /// `summary: false` is the picture alone: listing the front app's controls walks its whole window on the main
    /// thread (50–150 ms), which the notch's own asks never use and which stuttered the listening island.
    private func look(summary wanted: Bool = true) async -> [String: Any] {
        guard ScreenAccess.granted() else {
            ScreenAccess.request()
            return ["ok": false, "message": "Shua needs Screen Recording: System Settings → Privacy & Security → Screen & System Audio Recording → turn on ShuaCrew."]
        }
        let screen = self.screen
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            guard let display = content.displays.first(where: { $0.displayID == number }) ?? content.displays.first else { return ["ok": false, "message": "No display."] }
            let mine = Set(ownWindows())
            let skip = content.windows.filter { mine.contains(Int($0.windowID)) }
            let longest = 1568.0
            let scale = min(1, longest / Double(max(display.width, display.height)))
            let config = SCStreamConfiguration()
            config.width = Int(Double(display.width) * scale)
            config.height = Int(Double(display.height) * scale)
            config.showsCursor = true
            let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: skip), configuration: config)
            // Encoded off the main thread: a full-screen JPEG is tens of milliseconds the notch would otherwise wait.
            guard let jpeg = await Task.detached(operation: { NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.72]) }).value else { return ["ok": false, "message": "Couldn't encode the screenshot."] }
            let w = Double(image.width), h = Double(image.height)
            lastLook = (screen, w, h)
            return ["ok": true, "image": jpeg.base64EncodedString(), "summary": wanted ? summary(on: screen, width: w, height: h) : ""]
        } catch {
            return ["ok": false, "message": "Couldn't capture the screen: \(error.localizedDescription)"]
        }
    }

    private func summary(on screen: NSScreen, width: Double, height: Double) -> String {
        let read = ScreenElements.read(on: screen)
        var lines = ["Screenshot \(Int(width))×\(Int(height)) px. Front app: \(read["app"] as? String ?? SparkHands.target?.localizedName ?? "?"). Window: \(read["window"] as? String ?? "")."]
        let elements = (read["elements"] as? [[String: Any]] ?? []).prefix(140)
        if !elements.isEmpty {
            lines.append("Clickable (label · role · center x,y in screenshot px):")
            for e in elements {
                let num = { (k: String) in (e[k] as? NSNumber)?.doubleValue ?? 0 }
                let cx = Int((num("x") + num("w") / 2) * width), cy = Int((num("y") + num("h") / 2) * height)
                lines.append("- \(e["name"] as? String ?? "") · \(e["role"] as? String ?? "") · \(cx),\(cy)")
            }
        } else if !AXIsProcessTrusted() {
            lines.append("(Accessibility is off, so labels can't be read; turn on ShuaCrew in Privacy & Security → Accessibility.)")
        }
        return lines.joined(separator: "\n")
    }

    /// `SHUACREW_CLICK_DRY=1`: everything about a click runs (find, lock on, check before and after) except the click
    /// itself, so the path can be tested without touching the screen.
    private static let clickDry = ProcessInfo.processInfo.environment["SHUACREW_CLICK_DRY"] != nil

    private func click(_ a: [String: Any]) async -> [String: Any] {
        let right = a["right"] as? Bool ?? false, count = (a["double"] as? Bool ?? false) ? 2 : 1
        let force = a["force"] as? Bool ?? false
        if let label = (a["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty, a["x"] == nil {
            guard AXIsProcessTrusted() else { SparkHands.askForAccess(); return ["ok": false, "message": "Shua needs Accessibility access to click: Privacy & Security → Accessibility → ShuaCrew."] }
            guard let found = SparkPress.find(label) else { return ["ok": false, "message": "Couldn't find “\(label)” on screen. Look first, then click by x/y."] }
            let before = ClickCheck.state(at: found.center)
            let pressed = await GhostHands.shared.act(at: found.center, found.name, target: ClickCheck.frame(of: found.element)) { () -> Bool in
                if Self.clickDry { return false }
                if !right, count == 1, SparkPress.press(found) { return true }
                SparkHands.click(at: found.center, right: right, count: count)
                return false
            }
            return await verified(pressed ? "Pressed “\(found.name)”" : "Clicked “\(found.name)”", name: found.name, at: found.center, before: before)
        }
        guard let x = a["x"] as? Double, let y = a["y"] as? Double else { return ["ok": false, "message": "Give a label, or x and y from the last look."] }
        guard let look = lastLook else { return ["ok": false, "message": "Look at the screen first, so x/y mean something."] }
        var args: [String: Any] = ["type": "click", "x": x / look.width, "y": y / look.height, "double": count == 2]
        if right { args["button"] = "right" }
        if let label = a["label"] { args["label"] = label }
        let spot = SparkHands.eventPoint(x: x / look.width, y: y / look.height, on: look.screen)
        // Confirm the target first: if the screen says a different control is there, don't click it.
        let expected = (a["label"] as? String) ?? ""
        let target = ClickCheck.target(at: spot)
        if let target, target.control, !force, ClickMatch.compare(expected: expected, found: target.name) == .differs {
            Log.line("click refused: expected \(expected.prefix(40)), found \(target.name.prefix(40))")
            return ["ok": false, "message": "Not clicked: at that spot the screen shows “\(target.name)”, not “\(expected)”. The screen may have moved since your look. Look again and click the right spot, or click by label; pass force true only if “\(target.name)” really is what you want."]
        }
        let before = ClickCheck.state(at: spot)
        let name = target.flatMap { $0.name.isEmpty ? nil : $0.name } ?? (expected.isEmpty ? "that spot" : expected)
        let r = await GhostHands.shared.act(at: spot, expected.isEmpty ? (target?.name.isEmpty == false ? target!.name : "Clicking") : expected, target: target?.frame) { Self.clickDry ? (ok: true, message: "Clicked “\(name)”") : SparkHands.act(args, screen: look.screen) }
        guard r.ok else { GhostHands.shared.settle(confirmed: false, "Didn't click"); return ["ok": false, "message": r.message] }
        return await verified(r.message, name: name, at: spot, before: before)
    }

    /// After a click: did the screen show it took? Says so either way, on the cursor and to the brain.
    private func verified(_ done: String, name: String, at spot: CGPoint, before: [String: String]) async -> [String: Any] {
        if let what = await ClickCheck.confirm(at: spot, before: before) {
            GhostHands.shared.settle(confirmed: true, name)
            return ["ok": true, "verified": true, "message": "\(done). Confirmed: \(what)."]
        }
        GhostHands.shared.settle(confirmed: false, "No change seen")
        Log.line("click unverified: \(name.prefix(40))")
        return ["ok": true, "verified": false, "message": "\(done), but nothing I can read on screen changed afterwards: it may have missed, or the change isn't visible to me. Look at the screen to check before you go on, and don't tell them it worked until you've seen it."]
    }

    /// Where typing will land: the focused text field's caret area, if the app says.
    static func caret() -> CGPoint? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let el = focused else { return nil }
        let element = el as! AXUIElement
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pos as! AXValue, .cgPoint, &p)
        AXValueGetValue(size as! AXValue, .cgSize, &s)
        guard s.width > 0, s.height > 0, s.height < 400 else { return CGPoint(x: p.x + 20, y: p.y + 14) }
        return CGPoint(x: p.x + min(s.width / 2, 120), y: p.y + s.height / 2)
    }
}
