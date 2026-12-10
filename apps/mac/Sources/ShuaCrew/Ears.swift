import AVFoundation
import ShuaCrewCore
import Speech

/// Shua's ears between turns: "Hey Shua" (`shua.heyShua`) and talking over Shua while it speaks (`shua.bargeIn`).
/// One on-device recognizer on its own mic tap. Nothing is recorded, stored or sent anywhere: the words exist only
/// long enough to look for the name, or to tell your voice from Shua's own; if this Mac can't recognise speech on
/// the device, the ears stay off.
@MainActor
final class Ears {
    enum Mode: Equatable { case off, wake, barge }
    private(set) var mode: Mode = .off
    /// You've been heard (the name, or your voice over Shua's) and your words are being gathered.
    private(set) var capturing = false

    /// What Shua is saying right now (talking-over mode): its own words are never taken for yours.
    var spoken: () -> String = { "" }
    var onStart: (Mode) -> Void = { _ in }
    var onWords: (String) -> Void = { _ in }
    var onLevel: (Float) -> Void = { _ in }
    /// You went quiet: what you said ("" after "Hey Shua" alone).
    var onDone: (Mode, String) -> Void = { _, _ in }

    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var timer: Timer?
    private var mine = ""
    private var lastChange = Date()
    private var began = Date()
    private var session = 0
    /// Waiting for the name: the sound since this session began, for Whisper. Apple's recognizer doesn't know the
    /// word "Shua" (it writes "you up" or "Sheila"); Whisper does. So Apple only notices a greeting, and Whisper,
    /// on this Mac, says whether the name followed it.
    private var recorder: SpeechRecorder?
    private var greeted = false
    private var checking = false

    var available: Bool { recognizer?.supportsOnDeviceRecognition == true && SFSpeechRecognizer.authorizationStatus() == .authorized }

    func set(_ wanted: Mode) {
        guard wanted != mode, !capturing || wanted == .off else { return }
        stop()
        mode = wanted
        if wanted != .off { start() }
    }

    private func start() {
        guard let recognizer, recognizer.isAvailable, available || dry else {
            Log.line("ears: can't listen (recognizer \(recognizer?.isAvailable == true), on this Mac \(recognizer?.supportsOnDeviceRecognition == true), allowed \(SFSpeechRecognizer.authorizationStatus() == .authorized))")
            mode = .off; return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.contextualStrings = ["Shua", "Hey Shua"]
        self.request = request
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { Log.line("ears: no mic input"); mode = .off; return }
        input.removeTap(onBus: 0)
        // Waiting for the name, only sound reaches the recognizer (with the half second before it), so a quiet room
        // costs nothing. Talking over Shua needs every buffer: Shua's own voice is the thing to tell apart.
        let gate: WakeAudioGate? = mode == .wake ? WakeAudioGate() : nil
        let recorder = mode == .wake ? SpeechRecorder(input: format) : nil
        self.recorder = recorder; greeted = false; checking = false
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            if let gate { for b in gate.admit(buffer) { request.append(b); recorder?.append(b) } } else { request.append(buffer) }
            let level = Self.rms(buffer)
            Task { @MainActor in if self?.capturing == true { self?.onLevel(level) } }
        }
        do { engine.prepare(); try engine.start() } catch {
            Log.line("ears: mic failed: \(error.localizedDescription)")
            input.removeTap(onBus: 0); self.request = nil; mode = .off
            return
        }
        session += 1
        let id = session
        began = Date(); lastChange = Date(); mine = ""; dryHit = nil; lastHeard = ""
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let over = (result?.isFinal ?? false) || error != nil
            Task { @MainActor in
                guard let self, self.session == id else { return }
                if let text { self.heard(text) }
                if over { self.sessionEnded() }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
    }

    /// Snapshot runs only: note what would have been taken for you, and do nothing about it.
    var dry = false
    private(set) var dryHit: String?
    private(set) var lastHeard = ""

    /// A Bluetooth mic (AirPods) drops the headphones to call quality for as long as it is open, so the ears never
    /// open one: the talk keys still work there.
    static func micIsBluetooth() -> Bool {
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr, id != 0 else { return false }
        var transport: UInt32 = 0; size = UInt32(MemoryLayout<UInt32>.size)
        addr.mSelector = kAudioDevicePropertyTransportType
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &transport) == noErr else { return false }
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    private func heard(_ text: String) {
        if text != lastHeard { lastChange = Date() }
        lastHeard = text
        if mode == .wake, !greeted, HeyShua.greeted(text) { greeted = true }
        let found: String? = mode == .wake ? HeyShua.match(text) : mode == .barge ? BargeIn.novel(heard: text, spoken: spoken()) : nil
        guard let found else { return }
        if dry { dryHit = found; return }
        if found != mine || !capturing { lastChange = Date() }
        mine = found
        if !capturing { capturing = true; onStart(mode) }
        onWords(found)
    }

    private func tick() {
        let quiet = Date().timeIntervalSince(lastChange)
        if capturing {
            // The name alone waits a little less: you're about to be asked what you'd like.
            if quiet > (mine.isEmpty ? 0.8 : 1.1) { finish() }
        } else if mode == .wake, greeted, !checking, quiet > 0.6, let audio = recorder?.audio {
            checking = true
            let id = session
            Task { @MainActor in
                let read = await Whisper.shared.transcribe(audio) ?? ""
                guard self.session == id, self.mode == .wake, !self.capturing else { return }
                guard let rest = HeyShua.match(read) else { self.restart(); return }
                self.stop(); self.mode = .off
                self.onStart(.wake)
                self.onDone(.wake, rest)
            }
        } else if mode == .wake, !checking, Date().timeIntervalSince(began) > 50 {
            // A fresh session now and then keeps the recognizer's transcript (and memory) short.
            restart()
        }
    }

    private func finish() {
        let was = mode, said = mine
        stop(); mode = .off
        onDone(was, said)
    }

    private func sessionEnded() {
        if capturing { finish() } else if mode != .off { restart() }
    }

    private func restart() {
        let m = mode
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.mode == m, self.task == nil, m != .off else { return }
            self.start()
        }
    }

    private func stop() {
        session += 1
        timer?.invalidate(); timer = nil
        if task != nil || engine.isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        request?.endAudio(); task?.cancel()
        request = nil; task = nil
        if capturing { onLevel(0) }
        capturing = false; mine = ""; recorder = nil; greeted = false; checking = false
    }

    nonisolated private static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        return min(1, sqrt(sum / Float(n)) * 12)
    }

    /// Snapshot runs only: Whisper's reading of a sound file (no microphone involved).
    static func whisper(file: URL) async -> String {
        guard let audio = try? AVAudioFile(forReading: file), let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)), (try? audio.read(into: buffer)) != nil else { return "" }
        let recorder = SpeechRecorder(input: audio.processingFormat)
        recorder.append(buffer)
        return await Whisper.shared.transcribe(recorder.audio) ?? ""
    }

    /// Snapshot runs only: what the same on-device recognizer makes of a sound file (no microphone involved).
    static func transcribe(file: URL) async -> String {
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), r.supportsOnDeviceRecognition else { return "" }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.contextualStrings = ["Shua", "Hey Shua"]
        return await withCheckedContinuation { done in
            var finished = false
            r.recognitionTask(with: request) { result, error in
                guard !finished, (result?.isFinal ?? false) || error != nil else { return }
                finished = true
                done.resume(returning: result?.bestTranscription.formattedString ?? "")
            }
        }
    }
}
