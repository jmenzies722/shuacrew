import AVFoundation
import Foundation

/// Shua's natural voice: Kokoro-82M running on this Mac (MLX) in a small Python worker, one clip per sentence.
/// The runtime and model are the ones already installed in ~/.shuacrew/speech/installed. If they're missing, `ready`
/// stays false and Voice falls back to the Mac's own speech.
@MainActor
final class NeuralVoice: NSObject, AVAudioPlayerDelegate {
    static let voices: [(id: String, name: String, note: String)] = [
        ("am_michael", "Michael", "calm, friendly"), ("af_heart", "Heart", "warm, most natural"),
        ("am_puck", "Puck", "upbeat"), ("af_bella", "Bella", "bright"), ("am_fenrir", "Fenrir", "deep, confident"),
        ("af_nova", "Nova", "clear"), ("bf_emma", "Emma", "British, crisp"), ("bm_george", "George", "British, measured"),
    ]
    static var speaker: String {
        get { UserDefaults.standard.string(forKey: "shua.speaker") ?? "am_michael" }
        set { UserDefaults.standard.set(newValue, forKey: "shua.speaker") }
    }

    private(set) var ready = false
    /// True from the first sentence asked until the last clip has played.
    private(set) var busy = false
    var onBusy: ((Bool) -> Void)?

    private var process: Process?
    private var input: FileHandle?
    private var generation = 0
    private var counter = 0
    private var outstanding = Set<String>()
    private var clips: [Data] = []
    private var player: AVAudioPlayer?
    private var stopping = false

    private static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".shuacrew/speech/installed")

    func start() {
        let python = Self.home.appendingPathComponent("venv/bin/python")
        let script = (ProcessInfo.processInfo.environment["SHUA_SPEECH_DIR"].map { URL(fileURLWithPath: $0) } ?? Bundle.main.resourceURL?.appendingPathComponent("speech"))?
            .appendingPathComponent("kokoro_worker.py")
        guard let script, FileManager.default.isExecutableFile(atPath: python.path), FileManager.default.fileExists(atPath: script.path),
              FileManager.default.fileExists(atPath: Self.home.appendingPathComponent("models/kokoro").path) else {
            Log.line("voice: Kokoro not installed, using the Mac voice"); return
        }
        let p = Process()
        p.executableURL = python
        p.arguments = ["-I", script.path, Self.home.appendingPathComponent("models").path]
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.stopping else { return }
                self.ready = false
                Log.line("voice: Kokoro stopped; restarting in 3 s")
                try? await Task.sleep(for: .seconds(3))
                self.start()
            }
        }
        let started = Date()
        Task.detached { [weak self] in
            do {
                for try await line in outPipe.fileHandleForReading.bytes.lines {
                    guard let data = line.data(using: .utf8), let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    await self?.received(m, since: started)
                }
            } catch {}
        }
        do { try p.run() } catch { Log.line("voice: couldn't start Kokoro: \(error.localizedDescription)"); return }
        process = p
        input = inPipe.fileHandleForWriting
    }

    func stop() {
        stopping = true
        process?.terminate()
    }

    /// Speak one sentence (queued after anything already speaking).
    func say(_ text: String) {
        guard ready, let input else { return }
        counter += 1
        let id = "\(generation)-\(counter)"
        outstanding.insert(id)
        setBusy(true)
        guard let line = try? JSONSerialization.data(withJSONObject: ["id": id, "text": text, "speaker": Self.speaker, "speed": UserDefaults.standard.object(forKey: "shua.speechRate") as? Double ?? 1.06]) else { return }
        input.write(line + Data("\n".utf8))
    }

    /// Silence now: drop the queue and ignore clips still being made for it.
    func hush() {
        generation += 1
        outstanding.removeAll()
        clips.removeAll()
        player?.stop(); player = nil
        setBusy(false)
    }

    private func received(_ m: [String: Any], since started: Date) {
        switch m["type"] as? String {
        case "ready":
            ready = true
            Log.line("voice: Kokoro ready in \(Int(Date().timeIntervalSince(started) * 1000)) ms (\(Self.speaker))")
        case "audio":
            guard let id = m["id"] as? String, outstanding.contains(id), let b64 = m["data"] as? String, let wav = Data(base64Encoded: b64) else { return }
            clips.append(wav)
            if player == nil { playNext() }
        case "done", "error":
            if let id = m["id"] as? String { outstanding.remove(id) }
            if m["type"] as? String == "error" { Log.line("voice: Kokoro couldn't say a sentence") }
            settle()
        default: break
        }
    }

    private func playNext() {
        guard !clips.isEmpty else { player = nil; settle(); return }
        let wav = clips.removeFirst()
        guard let p = try? AVAudioPlayer(data: wav) else { Log.line("voice: couldn't open a Kokoro clip"); playNext(); return }
        p.delegate = self
        player = p
        if !p.play() { Log.line("voice: a Kokoro clip wouldn't play"); player = nil; playNext() }
    }

    private func settle() {
        if outstanding.isEmpty && clips.isEmpty && player == nil { setBusy(false) }
    }

    private func setBusy(_ on: Bool) {
        guard busy != on else { return }
        busy = on
        onBusy?(on)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard player === self.player else { return }
            self.player = nil
            self.playNext()
        }
    }
}
