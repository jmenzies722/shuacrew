import AVFoundation
import Foundation
import ShuaCrewCore

/// Accurate dictation: Whisper large-v3-turbo (whisper.cpp, Metal) running on this Mac as a small local server, kept warm
/// so a sentence comes back in about a second. Apple's recognizer still shows your words live while you talk; when you
/// stop, Whisper reads the same audio again and its text is what Shua answers. Nothing leaves the Mac. If the server or
/// the model is missing, dictation quietly stays on Apple's recognizer.
@MainActor
final class Whisper {
    static let shared = Whisper()

    /// On by default; Settings → Shua → Voice.
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "shua.whisper") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "shua.whisper"); if newValue { shared.start() } }
    }

    /// Names Whisper should spell right (it heard "Shua" as "Shihua" without them). Add your own with the
    /// `shua.whisperWords` default, comma-separated.
    static var vocabulary: String {
        let extra = UserDefaults.standard.string(forKey: "shua.whisperWords") ?? ""
        return "Hey Shua. Shua, ShuaCrew, NetShua, Brazework, HomePod, AirPods, Claude, Kokoro, Spotify, Apple Music\(learned.isEmpty ? "" : ", " + learned.joined(separator: ", ")). \(extra)"
    }

    /// App and people names from what Shua learned about this Mac, read once per launch.
    static let learned: [String] = {
        guard let profile = try? String(contentsOfFile: NSHomeDirectory() + "/.shuacrew/mac-profile.md", encoding: .utf8) else { return [] }
        return HeyShua.vocabulary(profile: profile)
    }()

    /// Words for Apple's live recognizer to favour.
    static var words: [String] {
        ["Shua", "Hey Shua", "ShuaCrew", "NetShua", "Brazework", "HomePod", "AirPods", "Claude", "Spotify"] + learned
    }

    /// A fixed port: a server left by the last launch is reused instead of loading the model twice.
    nonisolated static let port = 47831
    private static let model = URL(fileURLWithPath: NSHomeDirectory() + "/.shuacrew/models/ggml-large-v3-turbo-q5_0.bin")
    private static let binaries = ["/opt/homebrew/bin/whisper-server", "/usr/local/bin/whisper-server"]

    private(set) var ready = false
    private var process: Process?
    private var stopping = false

    func start() {
        guard Self.enabled, process == nil, !ready else { return }
        guard let binary = Self.binaries.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              FileManager.default.fileExists(atPath: Self.model.path) else {
            Log.line("whisper: not installed (brew install whisper-cpp, model in ~/.shuacrew/models); using Apple dictation")
            return
        }
        let started = Date()
        Task {
            if await Self.alive() { ready = true; Log.line("whisper: reusing the running server"); return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: binary)
            p.arguments = ["-m", Self.model.path, "--host", "127.0.0.1", "--port", "\(Self.port)", "-l", "en", "-t", "4"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { _ in
                Task { @MainActor in
                    let me = Whisper.shared
                    me.ready = false; me.process = nil
                    guard !me.stopping, Whisper.enabled else { return }
                    Log.line("whisper: server stopped; restarting in 5 s")
                    try? await Task.sleep(for: .seconds(5))
                    me.start()
                }
            }
            do { try p.run() } catch { Log.line("whisper: couldn't start: \(error.localizedDescription)"); return }
            process = p
            for _ in 0..<120 where !ready {
                try? await Task.sleep(for: .milliseconds(250))
                if await Self.alive() { ready = true }
            }
            Log.line(ready ? "whisper: ready in \(Int(Date().timeIntervalSince(started) * 1000)) ms" : "whisper: server didn't answer; using Apple dictation")
        }
    }

    func stop() {
        stopping = true
        process?.terminate()
    }

    /// Whisper's text for this audio (16 kHz mono), or nil to fall back to Apple's. Gives up after a few seconds so a
    /// stuck server never leaves you waiting.
    func transcribe(_ samples: [Float]) async -> String? {
        guard ready, samples.count > 16_000 / 4 else { return nil }
        let started = Date()
        let boundary = "shua-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
        }
        field("response_format", "json")
        field("temperature", "0")
        // Five candidates kept instead of one: measured here it fixed wrong word endings for about 0.07 s more.
        field("beam_size", "5")
        field("best_of", "5")
        field("prompt", Self.vocabulary)
        body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8)
        // A third of a second of quiet at each end: Whisper drops or invents words on clips that start or stop hard.
        let quiet = [Float](repeating: 0, count: 16_000 / 3)
        body += WhisperAudio.wav(quiet + samples + quiet)
        body += Data("\r\n--\(boundary)--\r\n".utf8)
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(Self.port)/inference")!, timeoutInterval: 6 + Double(samples.count) / 16_000 * 0.4)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], let raw = json["text"] as? String else { return nil }
            let text = WhisperAudio.clean(raw)
            Log.line("whisper: \(String(format: "%.1f", Double(samples.count) / 16_000)) s of speech in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
            return text.isEmpty ? nil : text
        } catch {
            Log.line("whisper: \(error.localizedDescription); using Apple's words")
            return nil
        }
    }

    private nonisolated static func alive() async -> Bool {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!, timeoutInterval: 0.8)
        request.httpMethod = "GET"
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}

/// The mic audio of one turn, converted to 16 kHz mono as it arrives (on the audio thread), for Whisper.
final class SpeechRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private let converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    /// About two minutes at most: a held push-to-talk can't grow without bound.
    private let limit = 16_000 * 120

    init(input: AVAudioFormat) { converter = AVAudioConverter(from: input, to: target) }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * 16_000 / buffer.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return buffer
        }
        guard error == nil, let data = out.floatChannelData?[0] else { return }
        lock.lock(); defer { lock.unlock() }
        guard samples.count < limit else { return }
        samples.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
    }

    var audio: [Float] { lock.lock(); defer { lock.unlock() }; return samples }
}
