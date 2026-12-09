import AVFoundation
import Speech

/// Talking with Shua. Listening runs on this Mac (Apple's on-device recognizer): live words while you speak, and the
/// turn ends by itself after a short pause. Shua's reply is spoken sentence by sentence as it streams in, so it starts
/// talking before the whole answer exists.
@MainActor
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    var onWords: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    /// You stopped talking (pause or stop()): the final words.
    var onFinished: ((String) -> Void)?
    var onSpeaking: ((Bool) -> Void)?

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var words = ""
    private var lastChange = Date()
    private var silenceTimer: Timer?
    private(set) var listening = false
    /// Push-to-talk: while the keys are held, silence never ends the turn; letting go does.
    var held = false

    private let synth = AVSpeechSynthesizer()
    private var pending = ""
    private var queued = 0
    var muted = UserDefaults.standard.bool(forKey: "shua.muted")

    override init() {
        super.init()
        synth.delegate = self
    }

    // MARK: listening

    func authorize(_ done: @escaping @MainActor (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { speech in
            AVCaptureDevice.requestAccess(for: .audio) { mic in
                Task { @MainActor in done(speech == .authorized && mic) }
            }
        }
    }

    func listen() {
        guard !listening else { return }
        stopSpeaking()
        guard let recognizer, recognizer.isAvailable else { onFinished?(""); return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        words = ""
        lastChange = Date()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let level = Self.rms(buffer)
            Task { @MainActor in self?.onLevel?(level) }
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            Log.line("mic failed: \(error.localizedDescription)")
            input.removeTap(onBus: 0)
            onFinished?("")
            return
        }
        listening = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            Task { @MainActor in
                guard let self, self.listening else { return }
                if let text, text != self.words { self.words = text; self.lastChange = Date(); self.onWords?(text) }
                if final || error != nil { self.finish() }
            }
        }
        // The turn ends on its own: 1.1 s quiet after you've said something, or 8 s of nothing at all.
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.listening else { return }
                let quiet = Date().timeIntervalSince(self.lastChange)
                if self.held { if quiet > 60 { self.finish() }; return }
                if (!self.words.isEmpty && quiet > 1.1) || (self.words.isEmpty && quiet > 8) { self.finish() }
            }
        }
    }

    /// Stop listening now and hand over what was heard.
    func finish() {
        guard listening else { return }
        listening = false
        held = false
        silenceTimer?.invalidate(); silenceTimer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        request?.endAudio()
        task?.cancel()
        task = nil; request = nil
        onLevel?(0)
        onFinished?(words.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func cancelListening() {
        guard listening else { return }
        listening = false
        held = false
        silenceTimer?.invalidate(); silenceTimer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        task?.cancel(); task = nil; request = nil
        onLevel?(0)
    }

    nonisolated private static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        return min(1, sqrt(sum / Float(n)) * 12)
    }

    // MARK: speaking

    private lazy var voice: AVSpeechSynthesisVoice? = {
        if let id = UserDefaults.standard.string(forKey: "shua.voice"), let v = AVSpeechSynthesisVoice(identifier: id) { return v }
        let english = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" }
        return english.first { $0.quality == .premium } ?? english.first { $0.quality == .enhanced } ?? AVSpeechSynthesisVoice(language: "en-US")
    }()

    /// Feed streamed words; whole sentences are spoken as soon as they're complete.
    func speak(streaming delta: String) {
        guard !muted else { return }
        pending += delta
        while let end = pending.firstMatch(of: #/[.!?…](\s|$)|\n/#), end.range.upperBound < pending.endIndex || pending.hasSuffix("\n") {
            let sentence = String(pending[..<end.range.upperBound])
            pending = String(pending[end.range.upperBound...])
            say(sentence)
        }
    }

    /// The reply is complete: speak whatever is left.
    func flush() {
        guard !muted else { pending = ""; return }
        let rest = pending; pending = ""
        say(rest)
    }

    private func say(_ raw: String) {
        let clean = raw
            .replacingOccurrences(of: #"```[\s\S]*?```"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[*_`#>|]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let u = AVSpeechUtterance(string: clean)
        u.voice = voice
        u.rate = 0.53
        u.prefersAssistiveTechnologySettings = false
        queued += 1
        if queued == 1 { onSpeaking?(true) }
        synth.speak(u)
    }

    func stopSpeaking() {
        pending = ""
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        if queued > 0 { queued = 0; onSpeaking?(false) }
    }

    var speaking: Bool { queued > 0 }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.queued > 0 else { return }
            self.queued -= 1
            if self.queued == 0 { self.onSpeaking?(false) }
        }
    }
}
