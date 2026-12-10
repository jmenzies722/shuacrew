import AVFoundation
import Foundation

/// Shua's natural voice: Kokoro-82M running on this Mac (MLX) in a small Python worker, one clip per sentence.
/// The runtime and model are the ones already installed in ~/.shuacrew/speech/installed. If they're missing, `ready`
/// stays false and Voice falls back to the Mac's own speech.
@MainActor
final class NeuralVoice: NSObject {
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
    /// Sound actually started coming out (not just queued): for timing Shua's first word.
    var onSound: (() -> Void)?
    private var firstSaidAt: Date?
    var onBusy: ((Bool) -> Void)?
    /// How loud Shua's voice is right now (0…1), about 40 times a second while speaking: the notch moves with it.
    var onLevel: ((Float) -> Void)?

    private var process: Process?
    private var input: FileHandle?
    private var generation = 0
    private var counter = 0
    private var outstanding = Set<String>()
    /// Clips go to one player node back to back, so sentences join with no gap; `scheduled` counts what's queued.
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    private var scheduled = 0
    private var engineReady = false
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
        if scheduled == 0 && firstSaidAt == nil { firstSaidAt = Date() }
        setBusy(true)
        guard let line = try? JSONSerialization.data(withJSONObject: ["id": id, "text": text, "speaker": Self.speaker, "speed": UserDefaults.standard.object(forKey: "shua.speechRate") as? Double ?? 1.06]) else { return }
        input.write(line + Data("\n".utf8))
    }

    /// Silence now: drop the queue and ignore clips still being made for it.
    func hush() {
        generation += 1
        outstanding.removeAll()
        scheduled = 0
        firstSaidAt = nil
        node.stop()
        onLevel?(0)
        setBusy(false)
    }

    private func received(_ m: [String: Any], since started: Date) {
        switch m["type"] as? String {
        case "ready":
            ready = true
            Log.line("voice: Kokoro ready in \(Int(Date().timeIntervalSince(started) * 1000)) ms (\(Self.speaker))")
        case "audio":
            guard let id = m["id"] as? String, outstanding.contains(id), let b64 = m["data"] as? String, let wav = Data(base64Encoded: b64) else { return }
            guard let buffer = Self.pcm(wav, format: format) else { Log.line("voice: couldn't read a Kokoro clip"); return }
            play(buffer, generation: generation)
        case "done", "error":
            if let id = m["id"] as? String { outstanding.remove(id) }
            if m["type"] as? String == "error" { Log.line("voice: Kokoro couldn't say a sentence") }
            settle()
        default: break
        }
    }

    private func setUpEngine() {
        guard !engineReady else { return }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        // The loudness of what's playing, for the notch (RMS per buffer, eased).
        node.installTap(onBus: 0, bufferSize: 512, format: format) { [weak self] buffer, _ in
            guard let data = buffer.floatChannelData?[0] else { return }
            let n = Int(buffer.frameLength)
            var sum: Float = 0
            for i in 0..<n { sum += data[i] * data[i] }
            let level = min(1, sqrt(sum / Float(max(n, 1))) * 5)
            Task { @MainActor in self?.onLevel?(level) }
        }
        // Headphones in or out, a new output picked: the engine stops; start it again.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in try? self?.engine.start() }
        }
        engineReady = true
    }

    private func play(_ buffer: AVAudioPCMBuffer, generation g: Int) {
        setUpEngine()
        if !engine.isRunning { do { try engine.start() } catch { Log.line("voice: audio engine wouldn't start: \(error.localizedDescription)"); return } }
        if scheduled == 0 {
            Log.line("voice: sound starts\(firstSaidAt.map { " \(Int(Date().timeIntervalSince($0) * 1000)) ms after the words" } ?? "")")
            firstSaidAt = nil
            onSound?()
        }
        scheduled += 1
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, g == self.generation else { return }
                self.scheduled -= 1
                if self.scheduled == 0 { self.onLevel?(0) }
                self.settle()
            }
        }
        if !node.isPlaying { node.play() }
    }

    /// A Kokoro clip (16-bit mono WAV) as a float buffer.
    static func pcm(_ wav: Data, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let bytes = [UInt8](wav)
        guard bytes.count > 12, String(decoding: bytes[0..<4], as: UTF8.self) == "RIFF" else { return nil }
        var i = 12
        while i + 8 <= bytes.count {
            let id = String(decoding: bytes[i..<i + 4], as: UTF8.self)
            let size = Int(UInt32(bytes[i + 4]) | UInt32(bytes[i + 5]) << 8 | UInt32(bytes[i + 6]) << 16 | UInt32(bytes[i + 7]) << 24)
            if id == "data" {
                let start = i + 8, end = min(bytes.count, start + size), frames = (end - start) / 2
                guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)), let out = buffer.floatChannelData?[0] else { return nil }
                for f in 0..<frames {
                    let lo = UInt16(bytes[start + 2 * f]), hi = UInt16(bytes[start + 2 * f + 1])
                    out[f] = Float(Int16(bitPattern: lo | hi << 8)) / 32768
                }
                buffer.frameLength = AVAudioFrameCount(frames)
                return buffer
            }
            i += 8 + size + (size & 1)
        }
        return nil
    }

    private func settle() {
        if outstanding.isEmpty && scheduled == 0 { setBusy(false) }
    }

    private func setBusy(_ on: Bool) {
        guard busy != on else { return }
        busy = on
        onBusy?(on)
    }
}
