import ShuaCrewCore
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
    /// The first sound of a reply is playing (Kokoro: the clip started; the Mac voice: it began speaking).
    var onSound: (() -> Void)? { didSet { neural.onSound = onSound } }
    /// Shua's own voice level while it speaks (0…1).
    var onSpeechLevel: ((Float) -> Void)?

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// The same mic audio, kept for Whisper to read again when you stop.
    private var recorder: SpeechRecorder?
    private var words = ""
    private var lastChange = Date()
    /// Whisper's reading started during the pause, before the turn ended: if nothing more was said after it began,
    /// it's the final words and the second of waiting for Whisper is already spent.
    private var draft: (task: Task<String?, Never>, at: Date)?
    private var silenceTimer: Timer?
    /// The fast judge (set by the notch): are these words a finished request? "done", "more" or nil.
    var judge: ((String) async -> String?)?
    /// The judge's latest answer, for the words it read; and the last words it was asked about.
    private var verdict: (words: String, value: EndOfTurn.Verdict)?
    private var judging: String?
    private(set) var listening = false
    /// Push-to-talk: while the keys are held, silence never ends the turn; letting go does.
    var held = false

    private let synth = AVSpeechSynthesizer()
    /// The natural voice; the Mac's own speech only covers for it while it's warming up or if it isn't installed.
    let neural = NeuralVoice()
    /// Off: always the Mac voice.
    static var natural: Bool {
        get { UserDefaults.standard.object(forKey: "shua.naturalVoice") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "shua.naturalVoice") }
    }
    private var pending = ""
    private var queued = 0
    var muted = UserDefaults.standard.bool(forKey: "shua.muted")

    override init() {
        super.init()
        synth.delegate = self
        neural.onBusy = { [weak self] _ in self?.updateSpeaking() }
        neural.onLevel = { [weak self] level in self?.onSpeechLevel?(level) }
        if Self.natural { neural.start() }
        Whisper.shared.start()
    }

    private var wasSpeaking = false
    private func updateSpeaking() {
        let now = speaking
        guard now != wasSpeaking else { return }
        wasSpeaking = now
        onSpeaking?(now)
    }

    // MARK: listening

    func authorize(_ done: @escaping @MainActor (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { speech in
            AVCaptureDevice.requestAccess(for: .audio) { mic in
                Task { @MainActor in done(speech == .authorized && mic) }
            }
        }
    }

    /// How long silence may last before you've said anything: shorter when Shua listens again on its own.
    private var patience: TimeInterval = 8

    func listen(patience: TimeInterval = 8) {
        guard !listening else { return }
        let t0 = CFAbsoluteTimeGetCurrent()
        self.patience = patience
        stopSpeaking()
        guard let recognizer, recognizer.isAvailable else { onFinished?(""); return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = Whisper.words
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        words = ""
        draft = nil
        verdict = nil; judging = nil
        lastChange = Date(); lastLoud = .distantPast; loudPeak = 0
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        let t1 = CFAbsoluteTimeGetCurrent()
        let recorder = Whisper.enabled ? SpeechRecorder(input: format) : nil
        self.recorder = recorder
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            recorder?.append(buffer)
            let level = Self.rms(buffer)
            Task { @MainActor in self?.onLevel?(level); self?.heardLevel(level) }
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
        Log.line("mic: listening \(Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)) ms after the ask to listen (input ready \(Int((t1 - t0) * 1000)) ms, engine start \(Int((CFAbsoluteTimeGetCurrent() - t1) * 1000)) ms)")
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            Task { @MainActor in
                guard let self, self.listening else { return }
                if let text, text != self.words { self.words = text; self.lastChange = Date(); self.onWords?(text) }
                if final || error != nil { self.finish() }
            }
        }
        // The turn ends on its own (EndOfTurn): ~0.55 s quiet once the fast judge says the request is finished, 1.1 s
        // without a verdict, up to 2.4 s when it says more is coming, or 8 s of nothing at all.
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.listening else { return }
                let quiet = Date().timeIntervalSince(self.lastChange)
                if self.held { if quiet > 60 { self.finish() }; return }
                // Apple's live words lag and miss quiet ones: while your voice is still clearly there the turn stays
                // open (up to 1.5 s more), so the end of a sentence isn't cut off before Whisper reads it.
                let voiced = Date().timeIntervalSince(self.lastLoud) < 0.6
                let current = self.verdict?.words == self.words ? self.verdict?.value : nil
                if EndOfTurn.finish(quiet: quiet, voiced: voiced, hasWords: !self.words.isEmpty, verdict: current, patience: self.patience) {
                    if current == .done, quiet < EndOfTurn.plainQuiet { Log.line("voice: ended at \(Int(quiet * 1000)) ms of quiet, the request was finished") }
                    self.finish(); return
                }
                self.startDraft(quiet: quiet, voiced: voiced)
                self.askJudge(quiet: quiet)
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
        let heard = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let audio = recorder?.audio ?? []
        recorder = nil
        // Apple's recognizer doubles as the voice detector: nothing heard means nothing said (Whisper would invent a
        // "Thank you." from room noise). Otherwise Whisper's more accurate reading of the same audio wins.
        // An instant command (volume, music, a timer…) is already understood: it doesn't wait a second for Whisper.
        let early = draft.flatMap { usable($0.at) ? $0.task : nil }
        draft = nil
        guard !heard.isEmpty, Whisper.enabled, Whisper.shared.ready, !isInstant(heard) else { early?.cancel(); onFinished?(heard); return }
        Task { @MainActor in
            let better: String?
            if let early { better = await early.value; Log.line("whisper: used the reading started in the pause") }
            else { better = await Whisper.shared.transcribe(audio) }
            if let better, better != heard { self.onWords?(better) }
            self.onFinished?(better ?? heard)
        }
    }

    /// Half a second of quiet after words: start Whisper on what's been said so far. If you carry on, it's dropped
    /// and the next pause starts another.
    private func startDraft(quiet: TimeInterval, voiced: Bool) {
        guard !held, !words.isEmpty, quiet > 0.45, !voiced, Whisper.enabled, Whisper.shared.ready, !isInstant(words),
              let audio = recorder?.audio else { return }
        if let draft, usable(draft.at) { return }
        draft?.task.cancel()
        let at = Date()
        draft = (Task { @MainActor in await Whisper.shared.transcribe(audio) }, at)
    }

    /// The words stood still for a moment: ask the fast judge whether they're a finished request, once per wording.
    /// Asked even while your voice is still audible, so the verdict is usually ready by the time you stop.
    private func askJudge(quiet: TimeInterval) {
        // judging: the last wording asked about (kept after the answer, so one that got no answer isn't asked again).
        guard let judge, !held, !words.isEmpty, quiet > EndOfTurn.askAfter, judging != words else { return }
        let said = words
        judging = said
        Task { @MainActor in
            let answer = await judge(said)
            guard self.listening, self.judging == said else { return }
            if let v = answer.flatMap(EndOfTurn.Verdict.init(rawValue:)) { self.verdict = (said, v) }
        }
    }

    /// A reading started at `at` is the whole of what you said when no new words and no voice came after it began.
    private func usable(_ at: Date) -> Bool { lastChange <= at && lastLoud <= at }

    /// True when what was heard can run without the brain (set by the notch).
    var isInstant: (String) -> Bool = { _ in false }

    /// Touch the mic's input ahead of time. The first touch after launch (or a new mic) takes ~160 ms on the main
    /// thread; done while the keys are still going down, listening starts without that wait. Doesn't open the mic.
    func warm() {
        guard !listening else { return }
        _ = engine.inputNode.outputFormat(forBus: 0)
    }

    private var lastLoud = Date.distantPast
    private var loudPeak: Float = 0
    /// Voice-level sound: at least half of this turn's loudest, so steady room noise or music doesn't count.
    private func heardLevel(_ level: Float) {
        loudPeak = max(loudPeak * 0.999, level)
        if level > 0.06, level > loudPeak * 0.5 { lastLoud = Date() }
    }

    func cancelListening() {
        guard listening else { return }
        listening = false
        held = false
        silenceTimer?.invalidate(); silenceTimer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        task?.cancel(); task = nil; request = nil
        recorder = nil
        draft?.task.cancel(); draft = nil
        verdict = nil; judging = nil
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
        // Don't wait for a whole first sentence: say its first phrase as soon as there is one, so Shua's voice starts
        // while the rest is still being written. Long sentences later on break at a comma too.
        if let cut = SpeechChunker.early(pending, first: !spokeThisReply) {
            say(String(pending[..<cut]))
            pending = String(pending[cut...])
        }
    }

    private var spokeThisReply = false

    /// The reply is complete: speak whatever is left.
    func flush() {
        guard !muted else { pending = ""; return }
        let rest = pending; pending = ""
        say(rest)
        spokeThisReply = false
    }

    private func say(_ raw: String) {
        let clean = raw
            .replacingOccurrences(of: #"```[\s\S]*?```"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[*_`#>|]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        spokeThisReply = true
        Log.line("voice: say \(Self.natural && neural.ready ? "kokoro" : "mac") \(clean.count) chars")
        if Self.natural && neural.ready {
            neural.say(clean)
            return
        }
        let u = AVSpeechUtterance(string: clean)
        u.voice = voice
        u.rate = 0.53
        u.prefersAssistiveTechnologySettings = false
        queued += 1
        updateSpeaking()
        synth.speak(u)
        onSound?()
    }

    func stopSpeaking() {
        pending = ""
        spokeThisReply = false
        neural.hush()
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        queued = 0
        updateSpeaking()
    }

    var speaking: Bool { queued > 0 || neural.busy }

    /// A short line in the chosen voice, to hear it.
    func sample() {
        stopSpeaking()
        let saved = muted; muted = false
        say("Hey, I'm Shua. This is how I sound.")
        muted = saved
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.queued > 0 else { return }
            self.queued -= 1
            self.updateSpeaking()
        }
    }
}
