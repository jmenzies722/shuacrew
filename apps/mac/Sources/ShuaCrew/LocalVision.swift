import AppKit
import CoreGraphics
import Darwin
import ShuaCrewCore

/// Shua's local eyes: a small GUI grounding model (UI-Venus-1.5-2B, 6-bit, on MLX) kept warm in its own process
/// (`apps/vision/vision_worker.py`), for controls the app doesn't name and the screen doesn't spell out (icons).
/// Measured on an M1 Pro: reading a new screen ~4.5 s (done in the background as soon as the screen settles while
/// Shua drives), then ~0.27 s a question. Frames go over an owner-only Unix socket and live in memory: nothing on
/// disk, nothing on the network. Off unless the runtime and model are installed (`apps/vision/setup.sh`).
actor LocalVision {
    static let shared = LocalVision()
    static let key = "shua.localVision"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".shuacrew/vision")
    static let modelDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".cache/huggingface/hub/models--mlx-community--UI-Venus-1.5-2B-6bit")
    static var installed: Bool {
        FileManager.default.isExecutableFile(atPath: home.appendingPathComponent("venv/bin/python").path)
            && FileManager.default.fileExists(atPath: modelDir.path) && script != nil
    }
    private static var script: URL? {
        let url = (ProcessInfo.processInfo.environment["SHUA_VISION_DIR"].map { URL(fileURLWithPath: $0) }
            ?? Bundle.main.resourceURL?.appendingPathComponent("vision"))?.appendingPathComponent("vision_worker.py")
        return url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    private var process: Process?
    private var ready = false
    private var starting: Task<Bool, Never>?
    private var frameID = 0
    private var sent: FrameSignature?
    private var lastUse = Date()
    private var idleTimer: Task<Void, Never>?
    private let socketPath = home.appendingPathComponent("run/eyes.sock").path

    /// Start the worker if it can run (installed, turned on). Returns once it answers, or false.
    func start() async -> Bool {
        if ready, process?.isRunning == true { return true }
        if let starting { return await starting.value }
        guard Self.enabled, Self.installed, let script = Self.script else { return false }
        let task = Task<Bool, Never> { await self.spawn(script) }
        starting = task
        let ok = await task.value
        starting = nil
        return ok
    }

    private func spawn(_ script: URL) async -> Bool {
        let run = Self.home.appendingPathComponent("run")
        try? FileManager.default.createDirectory(at: run, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let p = Process()
        p.executableURL = Self.home.appendingPathComponent("venv/bin/python")
        p.arguments = ["-I", script.path, socketPath]
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"; env["TRANSFORMERS_OFFLINE"] = "1"; env["TOKENIZERS_PARALLELISM"] = "false"
        p.environment = env
        // Started from a background task it would inherit utility priority (efficiency cores, slower GPU turns):
        // a click is waiting on it, so it runs as user-initiated work.
        p.qualityOfService = .userInitiated
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { _ in Task { await LocalVision.shared.stopped() } }
        let t = Date()
        do { try p.run() } catch { Log.line("vision: couldn't start: \(error.localizedDescription)"); return false }
        process = p
        // The worker prints READY once the model is loaded and the socket listens.
        let ok = await withTaskGroup(of: Bool.self) { g in
            g.addTask {
                do { for try await line in out.fileHandleForReading.bytes.lines where line == "READY" { return true } } catch {}
                return false
            }
            g.addTask { try? await Task.sleep(for: .seconds(60)); return false }
            let first = await g.next() ?? false
            g.cancelAll()
            return first
        }
        ready = ok
        sent = nil
        Log.line(ok ? "vision: local eyes ready in \(Int(Date().timeIntervalSince(t) * 1000)) ms" : "vision: local eyes didn't start")
        if !ok { p.terminate() } else { armIdle() }
        return ok
    }

    private func stopped() {
        ready = false; process = nil; sent = nil
    }

    func stop() {
        idleTimer?.cancel()
        process?.terminate()
        stopped()
    }

    /// The model holds ~2 GB: let it go after 10 minutes without driving or questions.
    private func armIdle() {
        lastUse = Date()
        idleTimer?.cancel()
        idleTimer = Task {
            try? await Task.sleep(for: .seconds(600))
            guard !Task.isCancelled else { return }
            if Date().timeIntervalSince(self.lastUse) >= 590 { Log.line("vision: resting after 10 min unused"); self.stop() }
        }
    }

    /// A settled screen: if it differs from the last one sent, the worker starts reading it now, so a question about
    /// it later costs only its own words. Unchanged screens are not sent again.
    @discardableResult
    func offer(_ image: CGImage) async -> Int? {
        guard await start() else { return nil }
        guard let frame = Self.bgra(image) else { return nil }
        if let sent, frame.signature.change(from: sent) < 0.01 { return frameID }
        frameID += 1
        let header: [String: Any] = ["op": "frame", "id": frameID, "w": frame.width, "h": frame.height, "bpr": frame.bytesPerRow, "bytes": frame.data.count]
        let path = socketPath
        let reply = await Task.detached { Self.request(path, header, frame.data, timeout: 5) }.value
        guard reply?["ok"] as? Bool == true else { Log.line("vision: frame not taken"); return nil }
        sent = frame.signature
        armIdle()
        return frameID
    }

    /// Where `target` is in `image`, as 0…1 of the picture, or nil. The first question about a new screen waits for
    /// its reading (~4.5 s); later ones ~0.3 s.
    func ground(_ target: String, in image: CGImage, zoom: Bool = false) async -> (x: Double, y: Double, ms: Int)? {
        guard let id = await offer(image) else { return nil }
        let t = Date()
        let path = socketPath
        // No frame id: if a newer screen arrived meanwhile, the answer is about the screen as it is now (same size).
        _ = id
        let reply = await Task.detached { Self.request(path, ["op": "ground", "target": String(target.prefix(200)), "zoom": zoom], nil, timeout: 25) }.value
        armIdle()
        let ms = Int(Date().timeIntervalSince(t) * 1000)
        guard let reply, reply["ok"] as? Bool == true, let x = (reply["x"] as? NSNumber)?.doubleValue, let y = (reply["y"] as? NSNumber)?.doubleValue,
              (0...1).contains(x), (0...1).contains(y) else {
            Log.line("vision: “\(target.prefix(40))” not found (\(reply?["why"] as? String ?? "no answer"), \(ms) ms)")
            return nil
        }
        Log.line("vision: “\(target.prefix(40))” at \(String(format: "%.3f,%.3f", x, y)) in \(ms) ms (model \(reply["ms"] ?? "?") ms)")
        return (x, y, ms)
    }

    // MARK: plumbing

    private struct Frame: Sendable { let data: Data; let width: Int; let height: Int; let bytesPerRow: Int; let signature: FrameSignature }

    /// The picture as BGRA bytes (what the worker reads) and its signature.
    private static func bgra(_ image: CGImage) -> Frame? {
        let w = image.width, h = image.height, bpr = w * 4
        var data = Data(count: bpr * h)
        let sig: FrameSignature? = data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bpr, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return FrameSignature.of(bgra: base.assumingMemoryBound(to: UInt8.self), width: w, height: h, bytesPerRow: bpr)
        }
        guard let sig else { return nil }
        return Frame(data: data, width: w, height: h, bytesPerRow: bpr, signature: sig)
    }

    /// One request on its own connection: a JSON line (plus raw bytes), one JSON line back. Blocking: run detached.
    private static func request(_ path: String, _ header: [String: Any], _ payload: Data?, timeout: Int) -> [String: Any]? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in for (i, b) in bytes.enumerated() { dst[i] = b } }
        let connected = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard connected == 0, var line = try? JSONSerialization.data(withJSONObject: header) else { return nil }
        line.append(10)
        if let payload { line.append(payload) }
        let wrote = line.withUnsafeBytes { raw -> Bool in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { return false }
                off += n
            }
            return true
        }
        guard wrote else { return nil }
        var reply = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while !reply.contains(10) {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { return nil }
            reply.append(buf, count: n)
        }
        return try? JSONSerialization.jsonObject(with: reply.prefix { $0 != 10 }) as? [String: Any]
    }
}
