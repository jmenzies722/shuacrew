import AppKit
import Combine
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

/// A panel that can take the keyboard (to type to Shua) without making ShuaCrew the active app, so the app you
/// were using stays in front and Shua's keys and clicks still land there.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns the notch: where it sits, when it opens, and how a question travels to the brain and back.
@MainActor
final class NotchController {
    let model = NotchModel()
    private let panel: NotchPanel
    private let brain: Brain
    private let voice = Voice()
    private let actions: ActionServer
    private var monitors: [Any] = []
    private var hotKeys: [HotKey] = []
    private var hoverTimer: DispatchWorkItem?
    private var collapseTimer: DispatchWorkItem?
    private var spokenTurn = false
    private let ducker = Ducker()
    private var duckWatch: AnyCancellable?
    private var muteWatch: AnyCancellable?
    private let meter = MusicMeter()
    private var meterWatch: AnyCancellable?
    private var restoreWork: DispatchWorkItem?
    private var screen: NSScreen = NSScreen.main ?? NSScreen.screens[0]
    private static let canvas = CGSize(width: 760, height: 560)

    init(brain: Brain, actions: ActionServer) {
        self.brain = brain
        self.actions = actions
        panel = NotchPanel(contentRect: NSRect(origin: .zero, size: Self.canvas), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        let host = DropHost(rootView: NotchView(m: model))
        host.sizingOptions = [] // the panel keeps its size; SwiftUI must not shrink it to the shape
        host.frame = NSRect(origin: .zero, size: Self.canvas)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        host.onHover = { [weak self] on in withAnimation(Theme.snappy) { self?.model.dropHover = on } }
        host.onDrop = { [weak self] urls in
            guard let self else { return }
            withAnimation(Theme.spring) { self.model.attachments += urls.filter { !self.model.attachments.contains($0) } }
            self.openPanel()
        }
        actions.ownWindows = { [weak self] in self.map { [$0.panel.windowNumber] } ?? [] }
        actions.onShow = { [weak self] card in
            guard let self, let i = self.model.turns.indices.last else { return "There's no answer to attach the card to." }
            withAnimation(Theme.spring) { self.model.turns[i].cards.append(card) }
            if self.model.mode == .rest && !self.model.locked { self.openPanel() }
            return "Shown."
        }
        actions.onTimer = { [weak self] seconds, label in self?.startTimer(seconds, label) ?? "" }
        actions.onCamera = { [weak self] on in withAnimation(Theme.snappy) { self?.model.cameraOn = on } }
        SettingsWindow.shared.notch = model
        SettingsWindow.shared.voice = voice
        Prefs.shared.onBrainChange = { [weak brain] in brain?.restart() }
        MacProfile.shared.onLearned = { [weak brain] in brain?.reset() }
        // The speech engine reads mute from here: the notch button, menu and Settings all flip model.muted.
        muteWatch = model.$muted.removeDuplicates().sink { [weak self] muted in
            guard let self else { return }
            self.voice.muted = muted
            if muted { self.voice.stopSpeaking() }
        }
        wire()
    }

    var windowNumber: Int { panel.windowNumber }
    var geometry: String { "panel \(panel.frame) content \(panel.contentView?.frame ?? .zero) screen \(screen.frame) notch \(model.notch)" }

    func start() {
        place()
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.place() }
        }
        watchPointer()
        Activity.shared.start()
        // The bars hear the song: a tap on Music/Spotify's own audio while it plays, off when it pauses.
        meter.onLevels = { bands, dt in MusicLevels.shared.update(bands, dt: dt) }
        meter.onState = { state in MusicLevels.shared.set(live: state == .live) }
        meterWatch = model.$playing.map { $0?.playing == true ? $0?.app : nil }.removeDuplicates().sink { [weak self] app in
            guard let self else { return }
            if let app { self.meter.start(app: app) } else { self.meter.stop(); MusicLevels.shared.set(live: false) }
        }
        // Music fades down while you talk and while Shua answers, and back up when it's done.
        duckWatch = model.$activity.removeDuplicates().sink { [weak self] activity in
            guard let self else { return }
            switch activity {
            case .listening, .speaking:
                self.restoreWork?.cancel()
                if let p = self.model.playing, p.playing { self.ducker.duck(p.app) }
            case .idle:
                let work = DispatchWorkItem { [weak self] in if self?.model.activity == .idle { self?.ducker.restore() } }
                self.restoreWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
            case .thinking:
                break // stay down between hearing you and answering
            }
        }
        if ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil {
            // Learn this Mac on first run (and weekly), a minute after launch so startup stays quick.
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { MacProfile.shared.learnIfStale() }
        }
        bindKeys()
        watchMusic()
        if ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil {
            voice.authorize { ok in if !ok { Log.line("speech or microphone not allowed yet") } }
        }
        Task { [weak self] in
            while let self, !self.brain.ready { try? await Task.sleep(for: .milliseconds(250)) }
            self?.model.brainReady = true
        }
    }

    // MARK: timer

    private var timerWork: DispatchWorkItem?

    /// Starts (or with 0, cancels) the notch timer. Returns what to tell Shua.
    func startTimer(_ seconds: Double, _ label: String?) -> String {
        timerWork?.cancel()
        guard seconds > 0 else {
            let had = model.timer != nil
            withAnimation(Theme.spring) { model.timer = nil }
            return had ? "Timer cancelled." : "There was no timer running."
        }
        let name = (label?.isEmpty == false ? label! : "Timer")
        withAnimation(Theme.spring) { model.timer = LiveTimer(label: name, end: Date().addingTimeInterval(seconds), total: seconds) }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            withAnimation(Theme.spring) { self.model.timer = nil }
            NSSound(named: "Glass")?.play()
            if self.model.mode == .rest && !self.model.locked {
                self.set(.peek)
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in if self?.model.mode == .peek { self?.set(.rest) } }
            }
            if !self.model.muted { self.voice.speak(streaming: name == "Timer" ? "Your timer is done.\n" : "\(name) is done.\n"); self.voice.flush() }
            Log.line("timer done: \(name)")
        }
        timerWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        return "Timer set: \(name), \(LiveTimer.clock(seconds)). It's counting down in the notch."
    }

    // MARK: placement

    /// The screen with a notch (the built-in display), else the main one; the panel hangs from its top edge.
    private func place() {
        screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.notch = CGSize(width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
            model.hasNotch = true
        } else {
            model.notch = CGSize(width: 180, height: max(24, NSStatusBar.system.thickness))
            model.hasNotch = false
        }
        let f = screen.frame
        panel.setFrame(NSRect(x: f.midX - Self.canvas.width / 2, y: f.maxY - Self.canvas.height, width: Self.canvas.width, height: Self.canvas.height), display: true)
    }

    /// Where the shape is on screen right now (AppKit coordinates), a little bigger so it's easy to hit.
    private func shapeRect(margin: CGFloat = 0) -> NSRect {
        let size = model.size, f = screen.frame
        return NSRect(x: f.midX - size.width / 2 - margin, y: f.maxY - size.height - margin, width: size.width + margin * 2, height: size.height + margin + 1)
    }

    // MARK: pointer: hover to peek, leave to rest, click outside to close

    private func watchPointer() {
        let moved: (NSEvent) -> Void = { [weak self] _ in Task { @MainActor in self?.pointerMoved() } }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: moved) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { e in moved(e); return e }) { monitors.append(l) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            Task { @MainActor in self?.clickedOutside() }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { [weak self] e in
            if e.keyCode == UInt16(kVK_Escape), self?.model.mode == .open { Task { @MainActor in self?.close() }; return nil }
            return e
        }) { monitors.append(l) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] e in
            guard let self else { return e }
            if e.type == .rightMouseDown { Task { @MainActor in self.showMenu(e) }; return nil }
            // Resting: a click opens Shua. Peeking: the click goes to the controls (play, skip, scrub…) and never opens
            // the chat by itself; the chat has its own button there.
            if self.model.mode == .rest { Task { @MainActor in self.openPanel() }; return nil }
            return e
        }) { monitors.append(l) }
    }

    /// Snapshots hold the notch still: the pointer and clicks don't change its state while they run.
    var frozen = false

    private func pointerMoved() {
        if frozen { return }
        let p = NSEvent.mouseLocation
        let inside = shapeRect(margin: model.mode == .rest ? 6 : 2).contains(p)
        panel.ignoresMouseEvents = !inside
        switch model.mode {
        case .rest where inside && Prefs.shared.hoverToPeek:
            hoverTimer?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.model.mode == .rest, self.shapeRect(margin: 6).contains(NSEvent.mouseLocation) else { return }
                self.set(.peek)
                if Prefs.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            }
            hoverTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Prefs.shared.hoverDelay, execute: work)
        case .peek where !inside:
            hoverTimer?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.model.mode == .peek, !self.shapeRect(margin: 2).contains(NSEvent.mouseLocation) else { return }
                self.set(.rest)
            }
            hoverTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        case .open where inside:
            collapseTimer?.cancel()
        default: break
        }
    }

    private func clickedOutside() {
        guard !frozen, model.mode == .open, !shapeRect(margin: 4).contains(NSEvent.mouseLocation) else { return }
        if model.turns.last?.confirm != nil { return } // a question is waiting for you: keep it on screen
        close()
    }

    private func set(_ mode: NotchModel.Mode) {
        if mode != .rest && model.mode == .rest && model.playing != nil { refreshMusic() } // fresh position for the scrubber
        withAnimation(Theme.spring) { model.mode = mode }
        // Let the spring finish before deciding whether the pointer is still over the (resized) shape.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.pointerMoved() }
    }

    func openPanel() {
        collapseTimer?.cancel()
        set(.open)
        panel.ignoresMouseEvents = false
        panel.makeKey()
    }

    func close() {
        collapseTimer?.cancel()
        if model.activity == .listening { voice.cancelListening(); model.activity = .idle }
        set(.rest)
        panel.resignKey()
        // Give the keyboard back to the app you were in.
        if let app = SparkHands.target { MacActions.bringToFront(app.bundleIdentifier, tries: 1) }
    }

    func toggle() { model.mode == .open ? close() : openPanel() }

    // MARK: keys

    private func bindKeys() {
        // ⌥Space: open the notch to type; again, close it.
        hotKeys.append(HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)) { [weak self] in Task { @MainActor in self?.toggle() } })
        // ⌃⌥Space: talk. Press again to stop listening early, or to cut Shua off mid-sentence.
        hotKeys.append(HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)) { [weak self] in Task { @MainActor in self?.talk() } })
        // ⌃⌥H: a letter on every button on screen; type it and Shua clicks.
        hotKeys.append(HotKey(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(controlKey | optionKey)) { Task { @MainActor in ClickHints.shared.toggle() } })
        watchHoldToTalk()
    }

    // MARK: wiring

    private func wire() {
        model.submit = { [weak self] text in self?.ask(text, spoken: false) }
        model.talk = { [weak self] in self?.talk() }
        model.stop = { [weak self] in
            guard let self else { return }
            self.brain.interrupt()
            self.voice.stopSpeaking()
            if let i = self.model.turns.indices.last, !self.model.turns[i].done { self.model.turns[i].done = true; self.model.turns[i].step = nil }
            self.model.activity = .idle
        }
        model.answer = { [weak self] id, ok in
            guard let self else { return }
            self.brain.confirm(id, ok)
            if let i = self.model.turns.indices.last { self.model.turns[i].confirm = nil }
            self.model.activity = .thinking(ok ? "Going ahead" : "Cancelling")
        }
        model.media = { [weak self] command in
            guard let self else { return }
            // Answer the tap at once; the player's own notification then confirms it.
            if command == "toggle", var p = self.model.playing {
                p.position = p.elapsed(at: Date()); p.stamp = Date(); p.playing.toggle()
                withAnimation(Theme.snappy) { self.model.playing = p }
            }
            if command == "love" { withAnimation(Theme.snappy) { self.model.loved = true } }
            Task.detached { _ = SparkHands.media(["command": command]) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.refreshMusic() }
        }
        model.seek = { [weak self] seconds in
            guard let self else { return }
            if var p = self.model.playing { p.position = seconds; p.stamp = Date(); self.model.playing = p }
            Task.detached { _ = SparkHands.media(["command": "seek", "seconds": seconds]) }
        }
        model.openPlayer = { [weak self] in
            let id = self?.model.playing?.app == "Spotify" ? "com.spotify.client" : "com.apple.Music"
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        }
        model.newChat = { [weak self] in
            guard let self else { return }
            self.brain.reset()
            self.voice.stopSpeaking()
            withAnimation(Theme.spring) { self.model.turns = []; self.model.activity = .idle }
        }
        model.close = { [weak self] in self?.close() }
        model.openSettings = { [weak self] in self?.close(); SettingsWindow.shared.show(.general) }
        model.openChats = { [weak self] in self?.close(); SettingsWindow.shared.show(.chats) }
        model.submitInApp = { [weak self] text in self?.ask(text, spoken: false, panel: false) }
        model.askLock = { [weak self] text in self?.ask(text, spoken: true) }
        model.cancelTimer = { [weak self] in _ = self?.startTimer(0, nil) }
        model.startTimer = { [weak self] seconds, label in _ = self?.startTimer(seconds, label) }
        model.open = { [weak self] in self?.openPanel() }

        voice.onWords = { [weak self] words in self?.model.heard = words }
        voice.onLevel = { [weak self] level in self?.model.level = level }
        voice.onFinished = { [weak self] words in
            guard let self else { return }
            self.model.heard = ""
            if words.isEmpty { if self.model.activity == .listening { self.model.activity = .idle }; return }
            self.ask(words, spoken: true)
        }
        voice.onSpeaking = { [weak self] on in
            guard let self else { return }
            if on { self.model.activity = .speaking }
            else if self.model.activity == .speaking { self.model.activity = .idle; self.scheduleCollapse() }
        }
    }

    // MARK: hold ⌃⌥ to talk

    private var holdTimer: DispatchWorkItem?
    private var holding = false

    /// Hold Control and Option together (nothing else) for a moment: Shua listens until you let go. A key pressed while
    /// they're down means you're using a shortcut (⌃⌥Space, ⌃⌥H, ⌃⌥←…), so it never starts, or it's dropped.
    private func watchHoldToTalk() {
        let flags: (NSEvent) -> Void = { [weak self] e in self?.modifiersChanged(e.modifierFlags) }
        let key: (NSEvent) -> Void = { [weak self] _ in self?.keyDuringHold() }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { e in flags(e); return e }) { monitors.append(l) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown], handler: key) { monitors.append(g) }
    }

    private func modifiersChanged(_ raw: NSEvent.ModifierFlags) {
        let mods = raw.intersection([.control, .option, .command, .shift])
        if mods == [.control, .option] && Prefs.shared.holdToTalk {
            guard holdTimer == nil, !holding else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.holdTimer = nil
                guard NSEvent.modifierFlags.intersection([.control, .option, .command, .shift]) == [.control, .option] else { return }
                if !self.voice.listening {
                    if self.model.activity == .speaking { self.voice.stopSpeaking(); self.model.activity = .idle }
                    self.talk()
                }
                guard self.voice.listening else { return }
                self.holding = true
                self.voice.held = true
            }
            holdTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
        } else {
            holdTimer?.cancel(); holdTimer = nil
            guard holding else { return }
            holding = false
            // Let the recogniser catch the last word you said before the keys came up.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.voice.listening else { return }
                self.voice.finish()
            }
        }
    }

    private func keyDuringHold() {
        holdTimer?.cancel(); holdTimer = nil
    }

    func talk() {
        if holding { return } // the keys are down: letting go ends the turn
        if voice.listening { voice.finish(); return }
        if model.activity == .speaking { voice.stopSpeaking(); return }
        collapseTimer?.cancel()
        if model.mode == .rest && !model.locked { set(.peek) }
        model.heard = ""
        model.activity = .listening
        voice.listen()
        if !voice.listening { model.activity = .idle }
    }

    func ask(_ text: String, spoken: Bool, panel showPanel: Bool = true) {
        collapseTimer?.cancel()
        voice.stopSpeaking()
        spokenTurn = spoken
        let locked = model.locked
        if model.mode != .open && !locked && showPanel { openPanel() }
        let selection = locked ? "" : (Selection.read()?.text ?? "")
        let files = locked ? [] : model.attachments.map(\.path)
        if !files.isEmpty { withAnimation(Theme.spring) { model.attachments = [] } }
        let looking = model.eye && !locked
        withAnimation(Theme.spring) {
            var turn = NotchModel.Turn(asked: text, spoken: spoken, looked: looking)
            turn.onLock = locked
            model.turns.append(turn)
            if model.turns.count > 30 { model.turns.removeFirst(model.turns.count - 30) }
        }
        model.activity = .thinking(looking ? "Looking at your screen" : "Thinking")
        Task {
            var image: String?
            if looking {
                let look = await actions.act("look", [:])
                image = look["image"] as? String
            }
            brain.ask(text, image: image, voice: spoken, locked: locked, recent: locked ? "" : Activity.shared.summary(), selection: selection, files: files) { [weak self] event in self?.handle(event) }
        }
    }

    private func handle(_ event: Brain.Event) {
        guard let i = model.turns.indices.last else { return }
        let speak = spokenTurn && !model.muted
        switch event {
        case .step:
            break
        case .delta(let text):
            model.turns[i].reply += text
            model.turns[i].step = nil
            if speak { voice.speak(streaming: text) } else if model.activity != .speaking { model.activity = .thinking("Answering") }
        case .tool(let name, let label):
            if model.turns[i].steps.last != label { model.turns[i].steps.append(label) }
            // The backup login takes up to a minute to warm: say so, so a spoken question isn't met with silence.
            if name == "account" && speak { voice.speak(streaming: "One sec, I'm switching to your backup account.\n") }
            model.turns[i].step = label
            // A new step after words: start the next part of the reply on its own line.
            if !model.turns[i].reply.isEmpty && !model.turns[i].reply.hasSuffix("\n") { model.turns[i].reply += "\n\n" }
            if !voice.speaking { model.activity = .thinking(label) }
        case .confirm(let id, let reason, let detail):
            model.turns[i].confirm = .init(id: id, reason: reason, detail: detail)
            model.activity = .thinking("Waiting for your OK")
            if model.mode != .open { openPanel() }
            if speak { voice.speak(streaming: "Before I \(reason), can I go ahead?\n") }
        case .done(let ms, _):
            model.turns[i].done = true
            model.turns[i].step = nil
            model.turns[i].ms = ms
            ChatHistory.shared.add(model.turns[i])
            if speak { voice.flush() }
            if !voice.speaking { model.activity = .idle; scheduleCollapse() }
        case .error(let message):
            model.turns[i].failed = message
            model.turns[i].done = true
            ChatHistory.shared.add(model.turns[i])
            model.turns[i].step = nil
            Log.line("turn failed: \(message.prefix(160))")
            // A spoken question gets a spoken answer, even when it's a failure: silence reads as "voice is broken".
            if speak { voice.flush(); voice.speak(streaming: "Sorry, I couldn't finish that one.\n") }
            if !voice.speaking { model.activity = .idle }
        }
    }

    /// After a spoken exchange, tuck the notch away again unless you're using it.
    private func scheduleCollapse() {
        guard spokenTurn, model.mode == .open, Prefs.shared.autoCollapse else { return }
        collapseTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.model.mode == .open, self.model.activity == .idle, self.model.turns.last?.confirm == nil,
                  !self.shapeRect(margin: 4).contains(NSEvent.mouseLocation) else { return }
            self.close()
        }
        collapseTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: work)
    }

    // MARK: music: told by the players when something changes, never polled

    private func watchMusic() {
        let center = DistributedNotificationCenter.default()
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            center.addObserver(forName: NSNotification.Name(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshMusic() }
            }
        }
        refreshMusic()
    }

    func refreshMusic() {
        Task {
            let now = await Task.detached { SparkHands.nowPlaying() }.value
            guard let now else { withAnimation(Theme.spring) { model.playing = nil }; return }
            let title = now["title"] as? String ?? "", artist = now["artist"] as? String ?? ""
            let sameTrack = model.playing?.title == title && model.playing?.artist == artist
            var art: NSImage? = sameTrack ? model.playing?.art : nil
            if art == nil, let raw = now["art"] as? String, !raw.isEmpty {
                if raw.hasPrefix("data:"), let comma = raw.firstIndex(of: ","), let data = Data(base64Encoded: String(raw[raw.index(after: comma)...])) {
                    art = NSImage(data: data)
                } else if let url = URL(string: raw), let (data, _) = try? await URLSession.shared.data(from: url) {
                    art = NSImage(data: data)
                }
            }
            var playing = NotchModel.Playing(title: title, artist: artist, app: now["app"] as? String ?? "",
                                             playing: now["playing"] as? Bool ?? false, art: art)
            playing.tint = sameTrack && model.playing?.art != nil ? model.playing!.tint : art.map(Theme.tint(of:)) ?? Theme.accent
            playing.position = now["position"] as? Double ?? 0
            playing.duration = now["duration"] as? Double ?? 0
            if !sameTrack { model.loved = false }
            withAnimation(Theme.spring) { model.playing = playing }
        }
    }

    // MARK: right-click menu

    private func showMenu(_ event: NSEvent) {
        let menu = NSMenu()
        func add(_ title: String, _ key: String = "", _ action: @escaping () -> Void) {
            let item = ClosureItem(title: title, key: key, action)
            menu.addItem(item)
        }
        add("Talk to Shua   hold ⌃⌥") { [weak self] in self?.talk() }
        add("Type to Shua   ⌥Space") { [weak self] in self?.openPanel() }
        add("New conversation") { [weak self] in self?.model.newChat() }
        menu.addItem(.separator())
        let muted = ClosureItem(title: "Speak replies", key: "") { [weak self] in self?.model.muted.toggle() }
        muted.state = model.muted ? .off : .on
        menu.addItem(muted)
        let voices = NSMenu()
        for v in NeuralVoice.voices {
            let item = ClosureItem(title: "\(v.name)  ·  \(v.note)", key: "") { [weak self] in
                guard let self else { return }
                NeuralVoice.speaker = v.id
                if !Voice.natural { Voice.natural = true; if !self.voice.neural.ready { self.voice.neural.start() } }
                self.voice.sample()
            }
            item.state = Voice.natural && NeuralVoice.speaker == v.id ? .on : .off
            voices.addItem(item)
        }
        voices.addItem(.separator())
        let basic = ClosureItem(title: "Mac voice (basic)", key: "") { [weak self] in Voice.natural = false; self?.voice.sample() }
        basic.state = Voice.natural ? .off : .on
        voices.addItem(basic)
        let voiceItem = NSMenuItem(title: "Voice", action: nil, keyEquivalent: "")
        voiceItem.submenu = voices
        menu.addItem(voiceItem)
        let eye = ClosureItem(title: "Always include my screen", key: "") { [weak self] in self?.model.eye.toggle() }
        eye.state = model.eye ? .on : .off
        menu.addItem(eye)
        let login = ClosureItem(title: "Open at login", key: "") {
            let service = SMAppService.mainApp
            if service.status == .enabled { try? service.unregister() } else { try? service.register() }
        }
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        add("Settings…", ",") { SettingsWindow.shared.show() }
        add("Learn my Mac again") { SettingsWindow.shared.show(.knowledge); MacProfile.shared.learn() }
        add("Set up permissions…") { SettingsWindow.shared.show(.permissions) }
        add("Open logs") { NSWorkspace.shared.open(Log.dir) }
        menu.addItem(.separator())
        add("Quit ShuaCrew", "q") { NSApp.terminate(nil) }
        NSMenu.popUpContextMenu(menu, with: event, for: panel.contentView!)
    }

    /// Ask for everything Shua uses, one real macOS prompt at a time (or the right Settings pane when there's no prompt).
    static func setUpPermissions() {
        let kinds: [PermissionCenter.Kind] = [.accessibility, .screen, .microphone, .speech, .calendars, .reminders, .contacts, .notifications]
        func next(_ i: Int) {
            guard i < kinds.count else { return }
            if PermissionCenter.status(kinds[i]) == "granted" { next(i + 1); return }
            PermissionCenter.request(kinds[i]) { _ in DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { next(i + 1) } }
        }
        next(0)
    }
}

final class ClosureItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, key: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
