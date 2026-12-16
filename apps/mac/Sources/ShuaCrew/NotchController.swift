import AppKit
import ShuaCrewCore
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
    let voice = Voice()
    let ears = Ears()
    private var earsTimer: Timer?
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
    let proactive = Proactive()
    private let look = LookToTalk()
    /// When the current brain question went, and whether its first word has arrived yet (for the speed log).
    private var askedAt = Date()
    private var firstWordSeen = true
    /// A spoken turn already said what it's doing (a tool came before any words).
    private var ackSpoken = false
    /// The screen, captured as soon as you start talking, so the question doesn't wait for it when you finish.
    private var prefetched: (at: Date, image: Task<String?, Never>)?
    private var lookTimer: Timer?
    /// The listening now was started by a glance (looking away before you speak cancels it).
    private var lookTurn = false
    private var lessonRunning = false
    private var lockWatch: AnyCancellable?
    /// Right ⌥ is held: what you say is typed where you're typing, not asked.
    private var dictating = false
    private var dictateTimer: DispatchWorkItem?
    private var restoreWork: DispatchWorkItem?
    private var screen: NSScreen = NSScreen.main ?? NSScreen.screens[0]
    private static let canvas = CGSize(width: 760, height: NotchModel.canvasHeight)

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
        host.onHover = { [weak self] on in
            guard let self, !self.model.swallowing else { return }
            self.model.dropHover = on
            if on, self.model.mode == .rest, Prefs.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            if !on { self.model.dropPreview = [] }
        }
        host.onPreview = { [weak self] urls in self?.model.dropPreview = urls }
        host.onDrop = { [weak self] urls in
            guard let self else { return }
            if Prefs.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
            let open = {
                withAnimation(Theme.spring) {
                    self.model.shelfJobs = []
                    self.model.attachments += urls.filter { !self.model.attachments.contains($0) }
                }
            }
            guard self.model.mode == .rest else {
                // Already open: the files just pop into the shelf.
                self.model.dropHover = false; self.model.dropPreview = []
                open(); self.openPanel(); return
            }
            // The swallow: the fanned files drop into the notch, then it opens onto the shelf.
            if self.model.dropPreview.isEmpty { self.model.dropPreview = urls }
            self.model.swallowing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) {
                self.model.swallowing = false
                self.model.dropHover = false
                self.model.dropPreview = []
                open()
                self.openPanel()
            }
        }
        actions.ownWindows = { [weak self] in self.map { [$0.panel.windowNumber] } ?? [] }
        Driving.shared.ownWindows = { [weak self] in self.map { [$0.panel.windowNumber] } ?? [] }
        actions.onShow = { [weak self] card in
            guard let self, let i = self.model.turns.indices.last else { return "There's no answer to attach the card to." }
            withAnimation(Theme.spring) { self.model.turns[i].cards.append(card) }
            SpeedLog.shared.card()
            if card.kind == "brief", !self.model.locked, !OrbHome.enabled {
                // The morning brief slides down from the notch as its own sheet, not into the chat.
                self.model.wakeGlance = false
                withAnimation(Theme.island) { self.model.brief = card }
                if self.model.mode != .open { self.set(.peek) }
                Sounds.play(.arrive)
                return "Shown as the morning sheet under the notch."
            }
            if self.model.mode == .rest && !self.model.locked && !self.model.tucked { self.openPanel(.card) }
            return "Shown."
        }
        actions.onTimer = { [weak self] seconds, label in self?.startTimer(seconds, label) ?? "" }
        actions.onCamera = { [weak self] on in withAnimation(Theme.snappy) { self?.model.cameraOn = on } }
        actions.onNotify = { [weak self] text, detail in self?.nudge(text, detail: detail); self?.flash(.proud); self?.celebrate() }
        watchMood()
        ScreenRewind.shared.ownWindows = { [weak self] in self.map { [$0.panel.windowNumber] } ?? [] }
        if ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil { ScreenRewind.shared.start() }
        actions.onRemind = { [weak self] text, at in self?.proactive.add(text, at: at) ?? "" }
        actions.onLive = { [weak self] id, a in if let a { self?.showActivity(a) } else { self?.endActivity(id) } }
        actions.onProgress = { [weak self] step, total, label in
            guard let self, let i = self.model.turns.indices.last else { return }
            withAnimation(Theme.snappy) {
                self.model.turns[i].progress = (step, max(step, total ?? self.model.turns[i].progress?.total ?? step))
                if let label, !label.isEmpty { self.model.turns[i].step = label; if self.model.turns[i].steps.last != label { self.model.turns[i].steps.append(label) } }
            }
        }
        actions.onCheck = { [weak self] ok, saw, missed in
            if ok { Driving.shared.verified() }
            guard let self, let i = self.model.turns.indices.last else { return }
            withAnimation(Theme.liquid) { self.model.turns[i].check = .init(ok: ok, saw: saw, missed: missed) }
            self.flash(ok ? .happy : .sorry)
            Log.line("self-check shown: \(ok ? "ok" : "not ok")")
        }
        Teach.shared.onChange = { [weak self] on in withAnimation(Theme.spring) { self?.model.watching = on } }
        model.editPlan = { [weak self] change in
            guard let self, let i = self.model.turns.indices.last, var p = self.model.turns[i].plan, !self.model.turns[i].planLocked else { return }
            change(&p)
            self.planWork?.cancel() // you touched it: it waits for you now
            self.model.planDeadline = nil
            withAnimation(Theme.snappy) { self.model.turns[i].plan = p }
        }
        model.decidePlan = { [weak self] go in self?.decidePlan(go) }
        actions.onTaskProgress = { [weak self] id, title, step in
            guard let self else { return }
            withAnimation(Theme.spring) {
                if let step {
                    if let i = self.model.tasks.firstIndex(where: { $0.id == id }) { self.model.tasks[i].step = step }
                    else { self.model.tasks.append(.init(id: id, title: title, step: step)) }
                } else { self.model.tasks.removeAll { $0.id == id } }
            }
        }
        proactive.nudge = { [weak self] text, detail in self?.nudge(text, detail: detail) }
        proactive.brief = { [weak self] in
            guard let self, !self.model.locked else { return }
            // Shua works on it quietly (the notch glows), then the sheet slides down with it.
            self.askBrain("Give me my morning brief. Find the weather where I am, my first meeting today, up to three important or urgent emails since yesterday, and suggest one focus for today from my reminders, tasks and calendar. Then call show once with kind brief: title \"Good morning\" (with my name if you know it), subtitle today's date, value the temperature now, items in this order: the weather (symbol for it, value high/low), the first meeting (value its time), each email (title the sender, detail the subject, symbol envelope.fill), and today's focus (symbol scope). Say one short sentence, no more.", spoken: Prefs.shared.speakNudges && !self.model.muted, panel: false)
        }
        model.dismissBrief = { [weak self] in
            guard let self else { return }
            withAnimation(Theme.island) { self.model.brief = nil }
            if self.model.mode == .peek { self.set(.rest) }
        }
        proactive.isLocked = { [weak self] in self?.model.locked ?? true }
        DayLog.shared.isLocked = { [weak self] in self?.model.locked ?? true }
        if ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil { DayLog.shared.start() }
        proactive.showSheet = { [weak self] card in self?.showSheet(card) ?? false }
        proactive.night = { [weak self] in self?.brain.night(locked: true) }
        proactive.nightSheet = { [weak self] in await self?.brain.nightSheet().flatMap { AnswerCard($0) } }
        proactive.nightShown = { [weak self] in self?.brain.nightShown() }
        QuickRunner.onGuest = { [weak self] on in self?.setGuest(on) ?? "" }
        QuickRunner.onDay = { [weak self] in self?.showDay() == true ? "Here's the rest of today." : nil }
        QuickRunner.onTips = { [weak self] in self?.showTips() == true ? "Here are a few things to try." : nil }
        QuickRunner.isPlaying = { [weak self] in self?.model.playing?.playing == true }
        model.setGuest = { [weak self] on in _ = self?.setGuest(on) }
        ClipHistory.shared.onRemote = { text in Glances.shared.handoff(text) }
        if ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil { Glances.shared.start(self) }
        TrophyCase.shared.load()
        TrophyCase.shared.onWin = { [weak self] _ in self?.flash(.proud); self?.celebrate() }
        Soundtrack.shared.isLocked = { [weak self] in self?.model.locked ?? true }
        if ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil { Soundtrack.shared.start(); watchPet() }
        proactive.offer = { [weak self] offer in self?.show(offer) }
        model.takeOffer = { [weak self] offer in
            guard let self else { return }
            self.model.offer = nil; self.model.wakeGlance = false
            Log.line("offer taken: \(offer.kind.rawValue)")
            // Picking up is done right here: your window comes forward and the desk goes back as you left it.
            if offer.kind == .resume, let done = Desk.resume(app: offer.app, window: offer.window) {
                Log.line("offer: \(done)")
                var turn = NotchModel.Turn(asked: "Pick up where I left off")
                turn.reply = done; turn.done = true
                withAnimation(Theme.spring) { self.model.turns.append(turn) }
                self.set(.rest)
                Sounds.play(.done); self.flash(.happy)
                return
            }
            self.ask(offer.ask, spoken: false)
        }
        model.dismissOffer = { [weak self] in
            guard let self else { return }
            Log.line("offer dismissed")
            withAnimation(Theme.island) { self.model.offer = nil }
            if self.model.mode == .peek, self.model.wakeGlance { self.set(.rest) }
        }
        proactive.start()
        lockWatch = model.$locked.removeDuplicates().dropFirst().sink { [weak self] locked in
            ScreenRewind.shared.locked = locked
            if locked { self?.proactive.awaySince = Date(); self?.model.offer = nil; Log.line("desk: remembered \(Desk.rememberNow()) windows at lock") }
            else { Task { @MainActor in self?.proactive.unlocked(); self?.glanceOnWake() } }
        }
        // Logging in (the app starting with the session) counts as coming back too.
        if ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil, ProcessInfo.processInfo.systemUptime < 600 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self, !self.model.locked else { return }
                self.proactive.offerOnUnlock(briefing: false, afterLogin: true)
            }
        }
        // Opening the lid (or waking the display) without a lock in between: the same glance.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600)) // the lock state settles first
                self?.glanceOnWake()
            }
        }
        SettingsWindow.shared.notch = model
        SettingsWindow.shared.voice = voice
        Prefs.shared.onBrainChange = { [weak brain] in brain?.restart() }
        MacProfile.shared.onLearned = { [weak brain] in brain?.reset() }
        // The speech engine reads mute from here: the notch button, menu and Settings all flip model.muted.
        muteWatch = model.$muted.removeDuplicates().sink { [weak self] muted in
            guard let self else { return }
            let was = self.voice.muted
            self.voice.muted = muted
            if muted { self.voice.stopSpeaking() }
            else if was, !self.model.locked { self.voice.speak(streaming: "Voice on.\n"); self.voice.flush() } // you hear it works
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
        watchSwipes()
        ClipHistory.shared.start()
        FocusWatch.shared.onChange = { [weak self] old, new in self?.focusChanged(from: old, to: new) }
        FocusWatch.shared.start()
        LiveDownloads.shared.onChange = { [weak self] a in self?.showActivity(a) }
        LiveDownloads.shared.onEnd = { [weak self] id in self?.endActivity(id) }
        LiveDownloads.shared.start()
        model.endActivity = { [weak self] id in self?.endActivity(id) }
        Activity.shared.start()
        // The bars hear the song: a tap on Music/Spotify's own audio while it plays, off when it pauses.
        meter.onLevels = { bands, dt in MusicLevels.shared.update(bands, dt: dt) }
        meter.onState = { state in MusicLevels.shared.set(live: state == .live) }
        meterWatch = model.$playing.map { $0?.playing == true ? $0?.app : nil }.removeDuplicates().sink { [weak self] app in
            guard let self else { return }
            // Only for the notch's bars: with the orb on there are none to drive. Opening the tap builds an audio
            // device, and that briefly cut Shua's voice off mid-word ("UK YUTE is p…") as a song started.
            if let app, !OrbHome.enabled { self.meter.start(app: app) } else { self.meter.stop(); MusicLevels.shared.set(live: false) }
        }
        // Music fades down while you talk and while Shua answers, and back up when it's done.
        duckWatch = model.$activity.removeDuplicates().sink { [weak self] activity in
            guard let self else { return }
            switch activity {
            case .listening, .speaking:
                if activity == .listening { self.comeBack() }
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
        OrbHome.shared.start(model)
        setUpLook()
        UndoLog.prune()
        GhostHands.shared.onHands = { [weak self] in self?.stepAside() }
        GhostHands.shared.onTakeover = { [weak self] in
            guard let self else { return }
            self.comeBack()
            Driving.shared.end()
            // You moved the mouse or typed while Shua was driving: stop it at once and say so.
            guard self.model.activity != .idle else { return }
            self.model.stop()
            if let i = self.model.turns.indices.last { self.model.turns[i].steps.append("You took over") }
            NSSound(named: "Pop")?.play()
        }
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
        armTimer()
        return "Timer set: \(name), \(LiveTimer.clock(seconds)). It's counting down in the notch."
    }

    /// Schedules the end of the running timer from its own `end` (after a start, a resume, or a change of time).
    private func armTimer() {
        timerWork?.cancel()
        guard let t = model.timer, t.pausedLeft == nil else { return }
        let name = t.label
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            withAnimation(Theme.spring) { self.model.timer = nil }
            NSSound(named: "Glass")?.play()
            self.celebrate(); self.flash(.happy)
            if self.model.mode == .rest && !self.model.locked {
                self.set(.peek)
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in if self?.model.mode == .peek { self?.set(.rest) } }
            }
            if !self.model.muted { self.voice.speak(streaming: name == "Timer" ? "Your timer is done.\n" : "\(name) is done.\n"); self.voice.flush() }
            Log.line("timer done: \(name)")
        }
        timerWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, t.end.timeIntervalSinceNow), execute: work)
    }

    /// Pause, or carry on from where it stopped.
    func pauseTimer() {
        guard var t = model.timer else { return }
        if let left = t.pausedLeft { t.pausedLeft = nil; t.end = Date().addingTimeInterval(left) } else { t.pausedLeft = t.left(at: Date()) }
        withAnimation(Theme.snappy) { model.timer = t }
        armTimer()
        Log.line("timer \(t.pausedLeft == nil ? "resumed" : "paused") with \(LiveTimer.clock(t.left(at: Date()))) left")
    }

    /// Set how much is left (a drag across the timer, or a minute more or less). Never below ten seconds.
    func setTimer(left: Double) {
        guard var t = model.timer else { return }
        let left = min(max(left, 10), 12 * 3600)
        if t.pausedLeft != nil { t.pausedLeft = left } else { t.end = Date().addingTimeInterval(left) }
        t.total = max(t.total, left)
        withAnimation(Theme.snappy) { model.timer = t }
        armTimer()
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
            // Only clicks on the notch itself: a click in Settings or Chats belongs to that window and must never open
            // (or be swallowed by) the notch.
            guard let self, e.window === self.panel else { return e }
            if e.type == .rightMouseDown { Task { @MainActor in self.showMenu(e) }; return nil }
            // Resting: a click opens Shua. Peeking: the click goes to the controls (play, skip, scrub…) and never opens
            // the chat by itself; the chat has its own button there.
            // One way in (owner, 2026-12-15): a click shows the same peek as resting the pointer there, at once;
            // the long panel only comes down for an answer (a tucked one comes back the same way).
            if self.model.mode == .rest && OrbHome.enabled {
                // The notch is quiet: a click on it opens (or closes) Shua's chat by the orb.
                Task { @MainActor in OrbHome.shared.toggleChat() }
                return nil
            }
            if self.model.mode == .rest {
                Task { @MainActor in
                    self.hoverTimer?.cancel()
                    if self.model.tucked { self.openPanel(.card) } else { self.set(.peek); withAnimation(Theme.spring) { self.model.peekCompact = false } }
                }
                return nil
            }
            if self.model.mode == .listen && self.model.dictating == nil { Task { @MainActor in self.openPanel() }; return nil }
            return e
        }) { monitors.append(l) }
    }

    /// Snapshots hold the notch still: the pointer and clicks don't change its state while they run.
    var frozen = false

    private func pointerMoved() {
        if frozen || aside { return }
        let p = NSEvent.mouseLocation
        let inside = shapeRect(margin: model.mode == .rest ? 6 : 2).contains(p)
        panel.ignoresMouseEvents = !inside
        let leaning = inside && model.mode == .rest
        if model.hover != leaning { model.hover = leaning }
        switch model.mode {
        case .rest where inside && Prefs.shared.hoverToPeek:
            hoverTimer?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.model.mode == .rest, self.shapeRect(margin: 6).contains(NSEvent.mouseLocation),
                      WorkAware.mayPeek(buttonDown: NSEvent.pressedMouseButtons != 0, sinceKey: Date().timeIntervalSince(self.lastKey), enabled: Prefs.shared.outOfWay) else { return }
                // An answer you typed over is waiting in there: the same gesture brings it back, keyboard untouched.
                if self.model.tucked { self.openPanel(.card); return }
                self.set(.peek)
                if Prefs.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
            }
            hoverTimer = work
            // Out of the way: the pointer has to rest there for a moment, however short the peek delay is set, so
            // passing over the notch on the way to a tab or a menu never opens it.
            DispatchQueue.main.asyncAfter(deadline: .now() + WorkAware.peekDelay(Prefs.shared.hoverDelay, enabled: Prefs.shared.outOfWay), execute: work)
        case .peek where inside && model.peekCompact:
            hoverTimer?.cancel()
            withAnimation(Theme.spring) { model.peekCompact = false }
        case .peek where !inside && model.lookLesson == nil && !model.wakeGlance && model.brief == nil:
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
        guard !frozen, !aside, model.mode == .open, !shapeRect(margin: 4).contains(NSEvent.mouseLocation) else { return }
        if model.turns.last?.confirm != nil { return } // a question is waiting for you: keep it on screen
        close()
    }

    func set(_ mode: NotchModel.Mode) {
        // The orb is home: nothing drops down from the notch (no peek, no listening island, no panel).
        if OrbHome.enabled && !model.locked && mode != .rest { if model.mode != .rest { model.mode = .rest }; return }
        if mode != .rest && model.mode == .rest && model.playing != nil { refreshMusic() } // fresh position for the scrubber
        // Opened while your pointer is elsewhere: Shua's own peek, so start slim.
        let compact = mode == .peek && model.mode != .peek && !shapeRect(margin: 6).contains(NSEvent.mouseLocation)
        withAnimation(mode == .listen || model.mode == .listen ? Theme.island : Theme.spring) {
            if mode == .peek && model.mode != .peek { model.peekCompact = compact }
            model.mode = mode
            if mode != .peek { model.wakeGlance = false }
        }
        // Let the spring finish before deciding whether the pointer is still over the (resized) shape.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.pointerMoved() }
    }

    /// Only an opening you made yourself (a click, ⌥Space, the menu) takes the keyboard. When Shua opens it (a spoken
    /// answer, a nudge, a question for you), the app you're typing in keeps the keys and the pointer.
    func openPanel(_ why: WorkAware.Opening = .youOpenedIt) {
        collapseTimer?.cancel()
        // Shua lives in the orb: everything the notch would have dropped down opens in the orb's chat instead.
        if OrbHome.enabled && !model.locked {
            if model.tucked { model.tucked = false }
            OrbHome.shared.showChat(focus: WorkAware.takesKeyboard(why, enabled: Prefs.shared.outOfWay))
            return
        }
        typing.reset()
        if model.tucked { model.tucked = false }
        set(.open)
        guard WorkAware.takesKeyboard(why, enabled: Prefs.shared.outOfWay) else { return }
        panel.ignoresMouseEvents = false
        if !aside { panel.makeKey() }
    }

    // MARK: moods

    private var moodFlash: (mood: Mood, until: Date)?
    private var thinkingSince: Date?
    private var moodTimer: Timer?
    private var lookWork: DispatchWorkItem?

    /// The eyes' mood follows what's happening: checked when Shua starts or stops working and every few seconds.
    private func watchMood() {
        model.$activity.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] a in
            guard let self else { return }
            if case .thinking = a { if self.thinkingSince == nil { self.thinkingSince = Date() } } else { self.thinkingSince = nil }
            self.refreshMood()
        }.store(in: &moodBag)
        let t = Timer(timeInterval: 4, repeats: true) { [weak self] _ in Task { @MainActor in self?.refreshMood() } }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        moodTimer = t
        GhostHands.shared.onGlide = { [weak self] x in
            guard let self, Prefs.shared.moods else { return }
            self.model.lookX = x
            self.ghostLooking = Date().addingTimeInterval(2.6)
            self.lookWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.model.lookX = 0 }
            self.lookWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
        }
    }
    private var moodBag = Set<AnyCancellable>()

    // MARK: pet mode

    private var petTimer: Timer?
    private var ghostLooking = Date.distantPast
    private(set) var pet = Pet.watching

    /// Left alone, the notch's eyes follow your pointer, wander when it has been still a while, and close when it
    /// has been still for five minutes. Four looks a second, and the face only redraws when the look changes.
    private func watchPet() {
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in Task { @MainActor in self?.petTick() } }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        petTimer = t
    }

    func petTick(idle given: Double? = nil, pointer: CGFloat? = nil) {
        guard Prefs.shared.pet, Prefs.shared.moods, heldMood == nil || given != nil, Date() > ghostLooking, model.activity == .idle, !model.locked,
              model.mode == .rest || model.mode == .peek, let screen = NSScreen.main else {
            if pet != .watching { pet = .watching; refreshMood() }
            return
        }
        let idle = given ?? CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved)
        let next = Pet.state(idle: idle)
        if next != pet { pet = next; refreshMood() }
        let x: Double
        switch next {
        case .watching: x = Pet.look(pointerX: Double(pointer ?? NSEvent.mouseLocation.x), mid: Double(screen.frame.midX), reach: Double(screen.frame.width / 2))
        case .bored: x = Pet.wander(at: Date().timeIntervalSinceReferenceDate)
        case .asleep: x = 0
        }
        if abs(Double(model.lookX) - x) > 0.05 { withAnimation(.easeOut(duration: next == .bored ? 0.6 : 0.22)) { model.lookX = CGFloat(x) } }
    }

    /// A moment worth a face: an answer landed (.happy), a background task finished (.proud), something failed (.sorry).
    func flash(_ mood: Mood) {
        guard Prefs.shared.moods, !model.locked else { return }
        moodFlash = (mood, Date().addingTimeInterval(mood.flashSeconds))
        refreshMood()
        DispatchQueue.main.asyncAfter(deadline: .now() + mood.flashSeconds + 0.05) { [weak self] in self?.refreshMood() }
    }

    /// A sheet under the notch that Shua opens by itself (the evening review). Only at a quiet moment: nothing
    /// showing, Shua idle, no Focus, and you're not mid-sentence at the keyboard. It leaves by itself after 20 s
    /// unless the pointer is on it. False: not now.
    func showSheet(_ card: AnswerCard, force: Bool = false) -> Bool {
        // With the orb, nothing drops from the notch: the sheet goes into the orb's chat. Asked for ("what can I
        // say", "my day"), it rides on that answer; offered by Shua (the evening review), it's a turn of its own.
        // Before this, Shua said "Here are a few things to try" and the list showed nowhere.
        if OrbHome.enabled && !model.locked {
            guard force || (model.activity == .idle && FocusWatch.shared.tint == nil && Date().timeIntervalSince(lastKey) > 20) else { return false }
            if runningQuick {
                orbSheet = card
            } else {
                var t = NotchModel.Turn(asked: "")
                t.cards = [card]; t.done = true
                withAnimation(Theme.spring) { model.turns.append(t) }
            }
            OrbHome.shared.showChat(focus: false)
            if !force { Sounds.play(.arrive) }
            return true
        }
        guard force || (!model.locked && model.mode == .rest && model.activity == .idle && model.brief == nil && FocusWatch.shared.tint == nil
                        && Date().timeIntervalSince(lastKey) > 20) else { return false }
        model.wakeGlance = false
        withAnimation(Theme.island) { model.brief = card }
        set(.peek)
        if !force { Sounds.play(.arrive) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.model.brief == card, !self.shapeRect(margin: 4).contains(NSEvent.mouseLocation) else { return }
            self.model.dismissBrief()
        }
        return true
    }

    /// Shua itself has the mic open: listening, dictating, or its ears (talking over, "Hey Shua"). Without the
    /// ears here, every spoken answer looked like a call to meeting mode whenever a call app was merely open.
    var micOurs: Bool { voice.listening || dictating || ears.mode != .off }

    /// Guest mode: the screen isn't sent, nothing is remembered or kept, and the conversation starts clean both ways.
    @discardableResult func setGuest(_ on: Bool) -> String {
        guard on != model.guest else { return on ? "Guest mode is already on." : "Guest mode is already off." }
        Guest.on = on
        if on { eyeBeforeGuest = model.eye; model.eye = false } else { model.eye = eyeBeforeGuest }
        withAnimation(Theme.spring) { model.guest = on; model.turns = [] }
        brain.guest(on)
        Log.line("guest mode \(on ? "on" : "off")")
        return on ? "Guest mode is on. Nothing is remembered, and I won't look at the screen unless asked." : "Guest mode is off. Welcome back."
    }
    private var eyeBeforeGuest = true

    /// The rest of today, as a sheet under the notch.
    /// "What can I say?": the short list of things worth knowing, drawn on the Mac.
    /// Says one short sentence in Shua's real voice and reports what the notch saw: the speaking state, the loudest
    /// level its bars were given, and whether the resting ear was showing them. For the snapshot run.
    func waveCheck() async -> (spoke: Bool, loudest: Float, live: Bool) {
        voice.speak(streaming: "Checking the wave.\n"); voice.flush()
        var spoke = false, loudest: Float = 0, live = false
        for _ in 0..<60 {
            try? await Task.sleep(for: .milliseconds(100))
            if model.activity == .speaking { spoke = true; loudest = max(loudest, model.level); live = live || model.live }
            else if spoke { break }
        }
        return (spoke, loudest, live)
    }

    @discardableResult func showTips() -> Bool {
        guard !model.locked, let card = AnswerCard(["kind": "brief", "title": "Try saying", "subtitle": "Hold ⌥Space, or type it",
                                                    "items": Tips.all.prefix(6).map { ["title": "\u{201C}\($0.say)\u{201D}", "detail": $0.does, "symbol": $0.symbol] }]) else { return false }
        if model.mode == .open { close() }
        return showSheet(card, force: true)
    }

    @discardableResult func showDay() -> Bool {
        guard !model.locked, let card = DayPlan.card() else { return false }
        if model.mode == .open { close() }
        return showSheet(card, force: true)
    }

    /// Today so far (time at the Mac, by app), on the same sheet as the evening review. Drawn here: nothing is sent.
    func showToday() {
        guard !model.locked else { return }
        let asks = ChatHistory.shared.items.filter { Calendar.current.isDateInToday($0.date) && !$0.asked.isEmpty }.count
        guard let card = DayLog.shared.card(asks: asks, tomorrow: nil, streak: Prefs.shared.trophies ? TrophyCase.shared.streak : 0) else { Feedback.refuse(); return }
        if model.mode == .open { close() }
        _ = showSheet(card, force: true)
    }

    /// An instant command is running: a sheet it opens belongs on its own answer.
    private var runningQuick = false
    private var orbSheet: AnswerCard?

    private var planWork: DispatchWorkItem?
    private var volumeWork: DispatchWorkItem?
    private var sleepWork: DispatchWorkItem?

    /// The music's sleep timer: pause after some minutes or when this song ends. nil turns it off.
    func sleepMusic(_ choice: MediaSmart.Sleep?, rehearsal: Bool = false) {
        sleepWork?.cancel(); sleepWork = nil
        let remaining = model.playing.map { $0.duration > 0 ? $0.duration - $0.elapsed(at: Date()) : 0 }
        guard let choice, let seconds = MediaSmart.sleepSeconds(choice, remaining: remaining) else { withAnimation(Theme.snappy) { model.sleepUntil = nil }; return }
        withAnimation(Theme.snappy) { model.sleepUntil = Date().addingTimeInterval(seconds) }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            withAnimation(Theme.snappy) { self.model.sleepUntil = nil }
            if !rehearsal, self.model.playing?.playing == true { self.model.media("pause") }
            Log.line("sleep timer: music paused")
        }
        sleepWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        Log.line("sleep timer: set for \(MediaSmart.left(seconds))")
    }

    /// Go (with the steps as you left them) or stop. Called by the card's buttons and by its countdown.
    func decidePlan(_ go: Bool) {
        planWork?.cancel(); planWork = nil
        model.planDeadline = nil
        guard let i = model.turns.indices.last, let p = model.turns[i].plan, !model.turns[i].planLocked else { return }
        brain.plan(model.turns[i].planID, steps: go && !p.result.isEmpty ? p.result : nil)
        withAnimation(Theme.liquid) {
            model.turns[i].planLocked = true
            if !go { model.turns[i].plan = nil }
        }
        model.activity = .thinking(go ? "Starting" : "Cancelling")
        Log.line("plan \(go ? "started with \(p.summary)" : "stopped")")
    }

    /// Something you were waiting for is done: confetti out of the notch. Quiet during a Focus and while locked.
    func celebrate(force: Bool = false) {
        guard force || (Prefs.shared.celebrate && !model.locked && FocusWatch.shared.tint == nil) else { return }
        model.confettiSeed += 1
        model.confetti = Date()
        let burst = model.confettiSeed
        DispatchQueue.main.asyncAfter(deadline: .now() + Confetti.seconds + 0.1) { [weak self] in
            if self?.model.confettiSeed == burst { self?.model.confetti = nil } // the timeline stops with the burst
        }
    }

    /// Snapshots hold one mood still to photograph it.
    var heldMood: Mood? { didSet { refreshMood() } }

    private func refreshMood() {
        if let heldMood { model.mood = heldMood; return }
        if let f = moodFlash, f.until <= Date() { moodFlash = nil }
        let dozing = pet == .asleep && model.activity == .idle && moodFlash == nil
        let next = !Prefs.shared.moods ? Mood.calm : dozing ? Mood.sleepy : Mood.pick(hour: Calendar.current.component(.hour, from: Date()),
            thinkingSeconds: thinkingSince.map { Date().timeIntervalSince($0) }, listening: model.activity == .listening, flash: moodFlash?.mood)
        if model.mood != next { withAnimation(.spring(response: 0.34, dampingFraction: 0.62)) { model.mood = next } }
    }

    // MARK: out of the way of your work

    private var typing = WorkAware.Typing()
    private var lastKey = Date.distantPast
    private var tuckedWork: DispatchWorkItem?

    /// A key went down in another app (our own windows never report here).
    private func workedElsewhere() {
        lastKey = Date()
        hoverTimer?.cancel() // typing: the pointer resting on the notch isn't a wish to peek
        guard !frozen, !aside else { return }
        var s = WorkAware.Showing()
        s.open = model.mode == .open
        s.glance = model.mode == .peek && model.wakeGlance && model.brief == nil
        guard s.open || s.glance else { typing.reset(); return }
        s.hasKeyboard = panel.isKeyWindow
        s.pointerInside = shapeRect(margin: 4).contains(NSEvent.mouseLocation)
        s.confirmWaiting = model.turns.last?.confirm != nil
        s.clips = model.showClips
        s.files = !model.attachments.isEmpty
        guard WorkAware.shouldTuck(s, enabled: Prefs.shared.outOfWay), typing.key(at: Date().timeIntervalSinceReferenceDate) else { return }
        tuck()
    }

    /// Snapshot runs only: Shua opens an answer by itself, then three keys "land" in another app. Nothing is typed
    /// anywhere; this walks the same path the key monitor does and reports what the real panel did.
    func rehearseOutOfWay(shot: (String) async -> Void) async -> String {
        var turn = NotchModel.Turn(asked: "What's the capital of Australia?", spoken: true)
        turn.reply = "Canberra. It was chosen in 1908 as a compromise between Sydney and Melbourne."; turn.done = true
        model.turns = [turn]
        openPanel(.spokenAsk)
        try? await Task.sleep(for: .milliseconds(900))
        let keptKeyboard = !panel.isKeyWindow, clicksPass = panel.ignoresMouseEvents || shapeRect(margin: 4).contains(NSEvent.mouseLocation)
        await shot("away-1-answer")
        let pointerOnNotch = shapeRect(margin: 4).contains(NSEvent.mouseLocation)
        frozen = false
        for _ in 0..<3 { workedElsewhere() }
        frozen = true
        try? await Task.sleep(for: .milliseconds(900))
        let tuckedAway = model.mode == .rest && model.tucked
        await shot("away-2-tucked")
        openPanel(.card)
        try? await Task.sleep(for: .milliseconds(900))
        let back = model.mode == .open && !model.tucked && !panel.isKeyWindow && model.turns.last?.reply.isEmpty == false
        await shot("away-3-back")
        model.turns = []; set(.rest)
        return "out of the way rehearsal: keyboard left alone \(keptKeyboard), clicks pass outside \(clicksPass), tucked after 3 keys \(tuckedAway), answer came back \(back), pointer was on the notch \(pointerOnNotch)"
    }

    /// Back into the notch without touching the answer, the voice or the app in front. A dot in the ear says an
    /// answer is waiting; resting the pointer on the notch (or ⌥Space) brings it back.
    /// A spoken ask with "keep it minimal" on: the notch stays a notch. Its ears show the wave while Shua thinks and
    /// talks, then a dot for the waiting answer; resting the pointer there, a click or ⌥Space brings the chat down.
    private func stayMinimal() {
        Log.line("minimal: spoken ask stays in the notch")
        endListenIsland(after: 0.15)
        withAnimation(Theme.spring) { model.tucked = true }
        tuckedWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            // Not while Shua is still on it: the dot goes three minutes after the answer, not after the question.
            guard let self else { return }
            if self.model.activity != .idle { self.stayMinimal(quiet: true) } else { withAnimation(Theme.spring) { self.model.tucked = false } }
        }
        tuckedWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 180, execute: work)
    }
    private func stayMinimal(quiet: Bool) {
        let work = DispatchWorkItem { [weak self] in withAnimation(Theme.spring) { self?.model.tucked = false } }
        tuckedWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 180, execute: work)
    }

    /// Snapshot runs only: one harmless spoken ask through the real brain with "keep it minimal" on. Reports whether
    /// the notch stayed closed the whole time, whether the wave's speaking state was seen, and whether the chat came
    /// down with the answer when asked for.
    private var noAutoTalk = false
    private var earsRehearsing = false
    /// The listening now open was started by auto-talk, right after Shua spoke: its own voice may still be in the room.
    private var autoListening = false
    private var echoRetries = 0
    /// When each recent answer was talked over. Three in a row inside a minute is not a person, it is Shua hearing
    /// itself and answering itself: the ears stay shut during answers until you use the talk keys or a minute passes.
    private var talkOvers: [Date] = []
    /// You started talking while Shua's hands were working (they're paused until you finish).
    private var talkWhileDriving = false
    private var earsRested = false
    private func talkedOverTooOften() -> Bool {
        talkOvers.removeAll { Date().timeIntervalSince($0) > 60 }
        let rest = talkOvers.count >= 3
        if rest != earsRested { earsRested = rest; Log.line(rest ? "ears: three talk-overs in a minute, not listening over answers for now" : "ears: listening over answers again") }
        return rest
    }

    /// Snapshot runs only. "Hey Shua": three phrases are synthesised to sound files (never played) and read by the
    /// same on-device recognizer. Talking over: Shua says two sentences aloud with its ears open, and nothing may be
    /// taken for you. Your own voice can't be rehearsed here.
    func rehearseEars() async -> String {
        var wake: [String] = []
        let dir = FileManager.default.temporaryDirectory
        let phrases = ProcessInfo.processInfo.environment["SHUACREW_EARS_ONLY"] != nil ? [] : ProcessInfo.processInfo.environment["SHUACREW_WAKE_PHRASES"]?.components(separatedBy: "|") ?? ["Hey Shua, what time is it", "Hey Shua", "Hey Shua, set a timer for five minutes"]
        for (i, phrase) in phrases.enumerated() {
            let file = dir.appendingPathComponent("shua-wake-\(i).aiff")
            let say = Process(); say.executableURL = URL(fileURLWithPath: "/usr/bin/say"); say.arguments = ["-o", file.path] + (phrase.hasPrefix("@") ? ["-v", String(phrase.dropFirst().prefix { $0 != ":" }), String(phrase.drop { $0 != ":" }.dropFirst())] : [phrase])
            try? say.run(); say.waitUntilExit()
            let apple = await Ears.transcribe(file: file)
            let read = HeyShua.greeted(apple) ? await Ears.whisper(file: file) : "(no greeting heard: \(apple))"
            try? FileManager.default.removeItem(at: file)
            wake.append("\u{201C}\(read)\u{201D} → \(HeyShua.match(read).map { "\u{201C}\($0)\u{201D}" } ?? "missed")")
        }
        let line = ProcessInfo.processInfo.environment["SHUACREW_EARS_LINE"] ?? "Tomorrow starts cool and climbs to fifty five by the afternoon. No rain is expected, so you can leave the umbrella at home."
        earsRehearsing = true; ears.dry = true
        let was = ears.spoken; ears.spoken = { line }
        ears.set(.barge)
        let opened = ears.mode == .barge
        voice.speak(streaming: line + "\n"); voice.flush()
        var spoke = false
        for _ in 0..<150 {
            try? await Task.sleep(for: .milliseconds(100))
            if voice.speaking { spoke = true } else if spoke { break }
        }
        try? await Task.sleep(for: .milliseconds(700))
        let heard = ears.lastHeard, hit = ears.dryHit
        let micBuffers = ears.buffers, micLoudest = ears.loudest
        let cancelling = ears.echoCancelled
        ears.set(.off); ears.dry = false; ears.spoken = was; earsRehearsing = false
        return "ears rehearsal: hey shua \(wake.joined(separator: "; ")). Talking over: ears open \(opened) (bluetooth mic \(Ears.micIsBluetooth())), echo cancelling \(cancelling), mic \(ears.micFormat) \(micBuffers) buffers loudest \(String(format: "%.3f", micLoudest)), Shua spoke \(spoke), mic heard \u{201C}\(heard)\u{201D}, taken for you: \(hit ?? "nothing"), echo filter would drop it \(BargeIn.echo(heard: heard, spoken: line))"
    }

    /// Which way Shua's ears are turned right now. Never while the usual listening has the mic, while locked or in
    /// guest mode, or in a test run; talking-over only during a spoken answer.
    private func updateEars() {
        guard !ears.capturing, !earsRehearsing else { return }
        let test = ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] != nil
        var want = Ears.Mode.off
        if !test, !Ears.micIsBluetooth(), !voice.listening, !model.locked, !model.guest, !model.muted || Prefs.shared.heyShua {
            if voice.speaking, spokenTurn, Prefs.shared.bargeIn, !model.muted, !talkedOverTooOften() { want = .barge }
            // Shua's hands are working: the ears stay open so you can say "stop" or change the job as it goes.
            else if Driving.shared.active, Driving.earsEnabled, !model.muted, !talkedOverTooOften() { want = .barge }
            else if Prefs.shared.heyShua, !voice.speaking, model.activity == .idle, model.dictating == nil { want = .wake }
        }
        ears.set(want)
    }

    /// Snapshot runs only: an action straight to the action server, as the brain would send it.
    func rehearseAct(_ name: String, _ a: [String: Any]) async -> [String: Any] { await actions.act(name, a) }
    func rehearseGroundSet(_ dir: String) async -> Int { await actions.exportGroundSet(to: dir) }
    func rehearseEyes() async -> String { await actions.rehearseEyes() }

    /// Snapshot runs only: guide mode refuses each hand action (and points for a named click), lets a wait-only
    /// batch through; double Esc stops a busy turn. The owner's guide setting is put back after.
    func rehearseGuide() async -> String {
        let was = Guide.on
        Guide.on = true
        defer { Guide.on = was }
        var out: [String] = []
        for (name, a) in [("click", ["label": "Apple"]), ("type", ["text": "x"]), ("key", ["keys": "cmd+n"]), ("scroll", [:]),
                          ("do", ["steps": [["do": "click", "label": "Apple"]]])] as [(String, [String: Any])] {
            let r = await actions.act(name, a)
            out.append("\(name)=\(r["ok"] as? Bool == true ? "RAN" : "refused")\((r["message"] as? String ?? "").hasPrefix("Pointed") ? "+pointed" : "")")
        }
        let wait = await actions.act("do", ["steps": [["do": "wait", "ms": 300]]])
        out.append("wait-only=\(wait["ok"] as? Bool == true ? "ran" : "refused: \(wait["message"] ?? "")")")
        var stopped = false
        let keep = DoubleEsc.shared.onStop
        DoubleEsc.shared.onStop = { stopped = true }
        DoubleEsc.shared.press(); DoubleEsc.shared.press()
        let two = stopped; stopped = false
        DoubleEsc.shared.press(); try? await Task.sleep(for: .milliseconds(700)); DoubleEsc.shared.press()
        let slow = stopped; stopped = false
        try? await Task.sleep(for: .milliseconds(700))
        DoubleEsc.shared.press(); DoubleEsc.shared.press(); DoubleEsc.shared.press()
        DoubleEsc.shared.onStop = keep
        out.append("esc-twice=\(two ? "stop" : "nothing") esc-slow=\(slow ? "stop" : "nothing") esc-thrice=\(stopped ? "one stop" : "nothing")")
        return out.joined(separator: " ")
    }

    /// Snapshot runs only: opens the mic the way the talk keys do, twice, and closes it at once without handing
    /// anything on. The log's "mic: listening" lines say how long each start held the app up.
    func micCheck() async {
        for _ in 0..<2 {
            voice.listen()
            try? await Task.sleep(for: .milliseconds(250))
            voice.cancelListening()
            try? await Task.sleep(for: .milliseconds(800))
        }
    }

    func rehearseMinimal(shot: (String) async -> Void) async -> String {
        // Room noise must never become a real ask in a test run: no listening again after the answer.
        noAutoTalk = true
        defer { noAutoTalk = false }
        model.turns = []; set(.rest)
        try? await Task.sleep(for: .milliseconds(500))
        ask("Say hi in three words.", spoken: true)
        var stayedClosed = true, spoke = false, thought = false, shotTaken = false
        for _ in 0..<300 {
            try? await Task.sleep(for: .milliseconds(100))
            if model.mode == .open { stayedClosed = false }
            if case .thinking = model.activity { thought = true }
            if model.activity == .speaking { spoke = true; if !shotTaken { shotTaken = true; await shot("minimal-1-speaking") } }
            if model.turns.last?.done == true, model.activity == .idle { break }
        }
        try? await Task.sleep(for: .milliseconds(600))
        let dot = model.tucked && model.mode == .rest
        await shot("minimal-2-waiting")
        openPanel(.card)
        try? await Task.sleep(for: .milliseconds(900))
        let came = model.mode == .open && model.turns.last?.reply.isEmpty == false
        await shot("minimal-3-chat")
        model.turns = []; set(.rest)
        return "minimal rehearsal: notch stayed closed \(stayedClosed), thinking seen \(thought), speaking seen \(spoke), answer waiting as a dot \(dot), chat came down with the answer \(came)"
    }

    private func tuck() {
        typing.reset()
        collapseTimer?.cancel()
        let answer = model.mode == .open && model.turns.last.map { !$0.reply.isEmpty || !$0.cards.isEmpty || !$0.done } == true
        Log.line("out of the way: tucked while you type (answer waiting: \(answer))")
        set(.rest)
        tuckedWork?.cancel()
        guard answer else { return }
        withAnimation(Theme.spring) { model.tucked = true }
        let work = DispatchWorkItem { [weak self] in withAnimation(Theme.spring) { self?.model.tucked = false } }
        tuckedWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 180, execute: work)
    }

    // MARK: out of the way of Shua's hands

    private var aside = false
    private var asideWork: DispatchWorkItem?

    /// While Shua clicks and types, the panel leaves the screen, so it can't cover the target, take the click or hold
    /// the keyboard (a key panel gets the keys even with another app in front). Its state is kept, and it comes back,
    /// without taking the keyboard, when the answer ends or the hands have been quiet for a few seconds.
    private func stepAside() {
        asideWork?.cancel()
        if !aside {
            aside = true
            hoverTimer?.cancel()
            panel.orderOut(nil)
        }
        let work = DispatchWorkItem { [weak self] in self?.comeBack() }
        asideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func comeBack() {
        asideWork?.cancel()
        guard aside else { return }
        aside = false
        panel.orderFrontRegardless()
        pointerMoved()
    }

    func close() {
        collapseTimer?.cancel()
        model.showClips = false
        if model.activity == .listening { voice.cancelListening(); model.activity = .idle }
        set(.rest)
        panel.resignKey()
        // Give the keyboard back to the app you were in.
        if let app = SparkHands.target { MacActions.bringToFront(app.bundleIdentifier, tries: 1) }
    }

    func toggle() {
        if OrbHome.enabled && !model.locked { OrbHome.shared.toggleChat(); return }
        // Talk-only notch: typing lives in the chat window.
        if !Prefs.shared.notchChat && !model.locked { model.openChat(); return }
        if aside { comeBack(); openPanel(); return }
        model.mode == .open ? close() : openPanel()
    }

    // MARK: live activities

    func showActivity(_ a: LiveActivity) {
        var a = a
        a.updated = Date()
        let isNew = !model.activities.contains { $0.id == a.id }
        let wasFinished = model.activities.first { $0.id == a.id }?.finished ?? false
        withAnimation(Theme.spring) {
            if let i = model.activities.firstIndex(where: { $0.id == a.id }) { model.activities[i] = a } else { model.activities.append(a) }
            if model.activities.count > 4 { model.activities.removeFirst(model.activities.count - 4) }
        }
        if isNew && !a.finished { Log.line("live: \(a.title)") }
        if a.finished && !wasFinished {
            if FocusWatch.shared.tint == nil { Sounds.play(.done) }
            // A finished one stays a few seconds, then goes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self, self.model.activities.first(where: { $0.id == a.id })?.finished == true else { return }
                self.endActivity(a.id)
            }
        }
    }

    func endActivity(_ id: String) {
        withAnimation(Theme.spring) { model.activities.removeAll { $0.id == id } }
    }

    // MARK: Focus

    /// A Focus turned on or off: the notch takes its colour (Theme.accent follows it), and a Dock profile with the
    /// Focus's name is switched to ("Default" when the Focus ends).
    private func focusChanged(from old: FocusWatch.Mode?, to new: FocusWatch.Mode?) {
        withAnimation(.easeInOut(duration: 0.6)) { model.objectWillChange.send() }
        let profiles = DockControl.profiles().map(\.name)
        let want = new?.name ?? (old != nil ? "Default" : nil)
        if let want, let name = profiles.first(where: { $0.caseInsensitiveCompare(want) == .orderedSame }) {
            Log.line("focus: dock → \(DockControl.perform(["op": "apply_profile", "name": name]).message)")
        }
        if let new { Desk.focusChanged(to: new.name) } // a window layout named after the Focus
        if let new, !model.locked {
            set(.peek); scheduleCollapse()
        }
    }

    // MARK: swipes on the notch

    private var swipe = CGPoint.zero
    private var swipeDone = false

    /// Two fingers on the notch: swipe sideways to skip songs (left: next, right: previous), pull down to open Shua,
    /// push up to tuck it away. Only while the notch is resting or peeking (open, two fingers scroll the answer).
    private func watchSwipes() {
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel], handler: { [weak self] e in
            // Only two fingers on the notch itself: scrolling in the app window (Chats, Settings) is that window's own.
            guard let self, e.window === self.panel, self.model.mode == .rest || self.model.mode == .peek, e.hasPreciseScrollingDeltas else { return e }
            self.swiped(e)
            return nil
        }) { monitors.append(l) }
    }

    private func swiped(_ e: NSEvent) {
        if e.phase == .began { swipe = .zero; swipeDone = false }
        if e.phase == .ended || e.phase == .cancelled { swipe = .zero; return }
        guard !swipeDone, e.momentumPhase == [] else { return }
        // Natural scrolling flips the deltas: undo that, so these are the way your fingers moved.
        let flip: CGFloat = e.isDirectionInvertedFromDevice ? 1 : -1
        swipe.x += e.scrollingDeltaX * flip
        swipe.y += e.scrollingDeltaY * flip
        if abs(swipe.x) > 55 && abs(swipe.x) > abs(swipe.y) * 1.4 {
            swipeDone = true
            guard model.playing != nil else { return }
            let way = swipe.x < 0 ? "next" : "previous"
            model.media(way)
            showSwipe(way)
        } else if swipe.y > 45 && swipe.y > abs(swipe.x) * 1.4 {
            // Fingers moved down: pull Shua open.
            swipeDone = true
            // Already open with nothing asked: a second pull shows the rest of today.
            if model.mode == .open, model.turns.isEmpty, model.attachments.isEmpty { showDay(); return }
            showSwipe("open")
            openPanel()
        } else if swipe.y < -45 && model.mode == .peek {
            swipeDone = true
            set(.rest)
        }
    }

    private func showSwipe(_ way: String) {
        if Prefs.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        withAnimation(Theme.snappy) { model.swiped = way }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in withAnimation(Theme.spring) { if self?.model.swiped == way { self?.model.swiped = nil } } }
    }

    // MARK: screen grab

    func grab() {
        if model.mode == .open { close() }
        let screen = self.screen
        ScreenGrab.start(excluding: [panel.windowNumber], notch: { NSPoint(x: screen.frame.midX, y: screen.frame.maxY - 20) }) { [weak self] url in
            guard let self, let url else { return }
            withAnimation(Theme.spring) {
                self.model.shelfJobs = []
                self.model.attachments = [url]
                self.model.grab = url
            }
            self.openPanel()
        }
    }

    // MARK: look to talk

    private func setUpLook() {
        look.onCharge = { [weak self] charge in
            guard let self else { return }
            let shown = self.model.mode == .rest && self.model.activity == .idle ? charge : 0
            if abs(shown - self.model.gaze) > 0.01 || shown == 0 { self.model.gaze = shown }
        }
        look.onLook = { [weak self] in self?.lookedAt() }
        model.calibrateLook = { [weak self] in self?.teachLook() }
        guard ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] == nil else { return }
        lookTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.updateLook() } }
        updateLook()
    }

    /// Camera on only when it can be useful: turned on and taught, Mac awake and unlocked, no call going on. While Shua
    /// is busy or the notch is open it keeps watching (so a look-away can cancel) but won't fire.
    private func updateLook() {
        if lessonRunning { return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let inCall = LookToTalk.callApps.contains(front) || LookToTalk.micInUseElsewhere(ourselves: micOurs)
        let wanted = LookToTalk.enabled && LookToTalk.calibration != nil && !model.locked && CGDisplayIsAsleep(CGMainDisplayID()) == 0 && !inCall
        if wanted && !look.running { Task { if let problem = await look.start() { Log.line("look to talk: \(problem)") } } }
        if !wanted && look.running { look.stop() }
        look.paused = model.mode != .rest || model.activity != .idle || voice.listening || voice.speaking || model.muted
    }

    /// A glance at the notch: listen, with a tiny tap so you know it caught you.
    private func lookedAt() {
        guard model.mode == .rest, model.activity == .idle, !voice.listening, !voice.speaking, !model.locked, !holding, !dictating else { return }
        if Prefs.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        NSSound(named: "Tink")?.play()
        lookTurn = true
        model.gaze = 0
        talk()
        Log.line("look to talk: listening")
        watchLookAway(since: Date(), away: nil)
    }

    /// Until you start speaking, looking away for a second puts it back to sleep, as if nothing happened.
    private func watchLookAway(since start: Date, away: Date?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.lookTurn else { return }
            guard self.voice.listening, self.model.activity == .listening else { self.lookTurn = false; return }
            if !self.model.heard.isEmpty { self.lookTurn = false; return } // you're talking: it's a real turn now
            let now = Date()
            let awayFor = self.look.looking ? nil : (away ?? now)
            if let awayFor, now.timeIntervalSince(awayFor) > 1.0, now.timeIntervalSince(start) > 0.8 {
                self.lookTurn = false
                self.voice.cancelListening()
                self.model.activity = .idle
                self.set(.rest)
                Log.line("look to talk: looked away, cancelled")
                return
            }
            self.watchLookAway(since: start, away: awayFor)
        }
    }

    /// Teaching Shua your look, right in the notch: look at it, then at your work; a ring fills for each.
    func teachLook() {
        guard !lessonRunning else { return }
        lessonRunning = true
        Task { @MainActor in
            defer {
                self.lessonRunning = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                    guard let self else { return }
                    withAnimation(Theme.spring) { self.model.lookLesson = nil }
                    self.set(.rest)
                    self.updateLook()
                }
            }
            withAnimation(Theme.spring) { self.model.lookLesson = .init(title: "Look at the notch", detail: "Eyes right here, like you're about to talk to Shua.", symbol: "eye") }
            self.set(.peek)
            if let problem = await self.look.start() {
                self.model.lookLesson = .init(title: "Camera needed", detail: problem, symbol: "video.slash", progress: 0)
                return
            }
            try? await Task.sleep(for: .milliseconds(1400))
            let notch = await self.watch(seconds: 1.6)
            withAnimation(Theme.spring) { self.model.lookLesson = .init(title: "Now look at your work", detail: "The middle of your screen, the way you'd read.", symbol: "arrow.down") }
            NSSound(named: "Tink")?.play()
            try? await Task.sleep(for: .milliseconds(1400))
            let work = await self.watch(seconds: 1.6)
            if let taught = GazeCalibration(notch: notch, screen: work) {
                self.look.use(taught)
                UserDefaults.standard.set(true, forKey: LookToTalk.key)
                self.model.objectWillChange.send()
                NSSound(named: "Glass")?.play()
                withAnimation(Theme.spring) { self.model.lookLesson = .init(title: "Got it", detail: "Glance at the notch, then just talk.", symbol: "checkmark", progress: 1, done: true) }
                Log.line("look to talk: taught (\(notch.count)+\(work.count) frames)")
            } else {
                withAnimation(Theme.spring) { self.model.lookLesson = .init(title: "Let's try that again", detail: notch.count < 4 || work.count < 4 ? "Couldn't see your face. Sit facing the screen, in some light." : "The two looks were too alike. Look right at the notch, then lower.", symbol: "arrow.clockwise") }
                Log.line("look to talk: couldn't learn (\(notch.count)+\(work.count) looks; camera \(look.frames) frames, \(look.faces) faces; last miss: \(LookToTalk.lastMiss))")
            }
        }
    }

    /// Collects one look while the ring fills.
    private func watch(seconds: Double) async -> [GazeSample] {
        let started = Date()
        let ticker = Timer.scheduledTimer(withTimeInterval: 1 / 20, repeats: true) { [weak self] t in
            Task { @MainActor in
                guard let self, self.model.lookLesson != nil else { t.invalidate(); return }
                self.model.lookLesson?.progress = min(1, Date().timeIntervalSince(started) / seconds)
            }
        }
        let got = await look.collect(seconds: seconds)
        ticker.invalidate()
        model.lookLesson?.progress = 1
        return got
    }

    // MARK: keys

    private func bindKeys() {
        // ⌥Space: open the notch to type; again, close it.
        hotKeys.append(HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey)) { [weak self] in Task { @MainActor in self?.toggle() } })
        // ⌃⌥Space: talk. Press again to stop listening early, or to cut Shua off mid-sentence.
        hotKeys.append(HotKey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)) { [weak self] in Task { @MainActor in self?.talk() } })
        // ⌃⌥H: a letter on every button on screen; type it and Shua clicks.
        hotKeys.append(HotKey(keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(controlKey | optionKey)) { Task { @MainActor in ClickHints.shared.toggle() } })
        // ⌃⌥G: draw a box on screen and give it to Shua.
        hotKeys.append(HotKey(keyCode: UInt32(kVK_ANSI_G), modifiers: UInt32(controlKey | optionKey)) { [weak self] in Task { @MainActor in self?.grab() } })
        // ⌃⌥V: the clipboard history.
        hotKeys.append(HotKey(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey)) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.model.mode == .open && self.model.showClips { self.close(); return }
                self.openPanel(); withAnimation(Theme.spring) { self.model.showClips = true }
            }
        })
        watchHoldToTalk()
    }

    // MARK: wiring

    private func wire() {
        model.submit = { [weak self] text in self?.ask(text, spoken: false) }
        model.fileAction = { [weak self] action in self?.runFileAction(action) }
        model.talk = { [weak self] in self?.talk() }
        DoubleEsc.shared.onStop = { [weak self] in
            guard let self else { return }
            guard self.model.activity != .idle || Driving.shared.active else { return }
            if Driving.shared.active { GhostHands.shared.takeOver("double Esc") }
            self.model.stop()
        }
        DoubleEsc.shared.start()
        model.stop = { [weak self] in
            guard let self else { return }
            self.brain.interrupt()
            self.voice.stopSpeaking()
            if let i = self.model.turns.indices.last, !self.model.turns[i].done { self.model.turns[i].done = true; self.model.turns[i].step = nil }
            self.model.activity = .idle
        }
        model.answer = { [weak self] id, ok in
            guard let self else { return }
            let decide: (Bool) -> Void = { ok in
                guard self.model.turns.last?.confirm?.id == id else { return } // already answered
                self.brain.confirm(id, ok)
                if let i = self.model.turns.indices.last { self.model.turns[i].confirm = nil }
                Driving.shared.waitingForYes(nil)
                self.model.activity = .thinking(ok ? "Going ahead" : "Cancelling")
            }
            // A yes to something that sends, deletes or pushes is yours alone: Touch ID (or the Mac's password) first.
            guard ok, Prefs.shared.touchToApprove else { decide(ok); return }
            let reason = self.model.turns.last?.confirm?.reason ?? "go ahead"
            self.model.activity = .thinking("Confirm with Touch ID")
            Approval.check("let Shua \(reason)") { passed in
                if !passed { Log.line("approval: Touch ID declined") }
                decide(passed)
            }
        }
        model.media = { [weak self] command in
            guard let self else { return }
            // Answer the tap at once; the player's own notification then confirms it.
            if command == "toggle", var p = self.model.playing {
                p.position = p.elapsed(at: Date()); p.stamp = Date(); p.playing.toggle()
                withAnimation(Theme.snappy) { self.model.playing = p }
            }
            if command == "love" { withAnimation(Theme.snappy) { self.model.loved = true } }
            if let app = self.model.playing?.app, SparkHands.browsers.contains(app) { Task.detached { SparkHands.browserCommand(app, command) } }
            else { Task.detached { _ = SparkHands.media(["command": command]) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.refreshMusic() }
        }
        model.mediaDo = { [weak self] args in
            nonisolated(unsafe) let a = args
            Task.detached { _ = SparkHands.media(a) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.refreshMusic() }
        }
        model.readPlayerModes = { [weak self] in
            guard let self, let app = self.model.playing?.app else { return }
            self.model.volume = Double(UndoLog.currentVolume() ?? Int(self.model.volume))
            Task.detached {
                guard let raw = SparkHands.playerModes(app) else { return }
                let modes = MediaSmart.modes(raw)
                await MainActor.run { [weak self] in self?.model.shuffle = modes.shuffle; self?.model.repeatMode = modes.repeatMode }
            }
        }
        model.setVolume = { [weak self] level in
            guard let self else { return }
            self.model.volume = level
            self.volumeWork?.cancel() // a drag sends the last value, not every one on the way
            let work = DispatchWorkItem { Task.detached { _ = SparkHands.media(["command": "volume", "level": level]) } }
            self.volumeWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
        }
        model.setSleep = { [weak self] choice in self?.sleepMusic(choice) }
        model.seek = { [weak self] seconds in
            guard let self else { return }
            if var p = self.model.playing { p.position = seconds; p.stamp = Date(); self.model.playing = p }
            if let app = self.model.playing?.app, SparkHands.browsers.contains(app) { Task.detached { SparkHands.browserCommand(app, "seek", seconds: seconds) } }
            else { Task.detached { _ = SparkHands.media(["command": "seek", "seconds": seconds]) } }
        }
        model.openPlayer = { [weak self] in
            let id = ["Spotify": "com.spotify.client", "Google Chrome": "com.google.Chrome", "Safari": "com.apple.Safari"][self?.model.playing?.app ?? ""] ?? "com.apple.Music"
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
        model.openChat = { [weak self] in
            if OrbHome.enabled { OrbHome.shared.showChat(focus: true); return }
            self?.close(); SettingsWindow.shared.show(.chats)
        }
        model.openChats = { [weak self] in self?.close(); SettingsWindow.shared.show(.chats) }
        model.submitInApp = { [weak self] text in self?.ask(text, spoken: false, panel: false) }
        model.askLock = { [weak self] text in self?.ask(text, spoken: true) }
        model.cancelTimer = { [weak self] in _ = self?.startTimer(0, nil) }
        model.pauseTimer = { [weak self] in self?.pauseTimer() }
        model.adjustTimer = { [weak self] by in if let self, let t = self.model.timer { self.setTimer(left: t.left(at: Date()) + by) } }
        model.scrubTimer = { [weak self] left in self?.setTimer(left: left) }
        model.showToday = { [weak self] in self?.showToday() }
        model.party = { [weak self] in self?.celebrate(force: true) }
        model.openActivity = { a, reveal in
            guard let path = a.path else { return }
            let url = URL(fileURLWithPath: path)
            if reveal || !a.finished { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSWorkspace.shared.open(url) }
        }
        model.startTimer = { [weak self] seconds, label in _ = self?.startTimer(seconds, label) }
        model.open = { [weak self] in self?.openPanel() }
        model.startGrab = { [weak self] in self?.grab() }

        voice.judge = { [weak self] words in await self?.brain.decide(complete: words) }
        // Cancel / Allow on the working orb, next to the button it would press: the same answer as the chat's card
        // (Touch ID first when the owner asked for it).
        Driving.shared.orb.onAnswer = { [weak self] ok in
            guard let self, let id = self.model.turns.last?.confirm?.id else { return }
            self.model.answer(id, ok)
        }
        voice.onWords = { [weak self] words in
            guard let self else { return }
            // Shua's own words coming back through the mic are never shown as yours.
            if self.autoListening, let said = self.model.turns.last?.reply, BargeIn.echo(heard: words, spoken: said) { return }
            self.model.heard = words
        }
        voice.isInstant = { [weak self] words in self?.model.attachments.isEmpty == true && QuickCommand.parse(words).map(QuickRunner.local) == true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.voice.warm() }
        voice.onLevel = { [weak self] level in self?.model.level = level; VoiceWave.shared.push(level) }
        voice.onSpeechLevel = { [weak self] level in
            guard let self, self.model.activity == .speaking else { return }
            // Eased: quick to rise, slower to fall, so the notch moves with the voice without flicker.
            let now = self.model.level
            self.model.level = level > now ? now + (level - now) * 0.6 : now + (level - now) * 0.25
        }
        voice.onFinished = { [weak self] words in
            guard let self else { return }
            Log.line("listen: loudest mic level \(String(format: "%.3f", VoiceWave.shared.loudest)) (0 means no sound reached the wave)")
            if self.dictating {
                self.dictating = false
                if self.model.activity == .listening { self.model.activity = .idle }
                Dictation.insert(words)
                // The island confirms where the words went, then tucks itself away.
                if !words.isEmpty { self.model.heard = words }
                withAnimation(Theme.snappy) { self.model.dictating?.phase = .pasted }
                Sounds.play(words.isEmpty ? .away : .done)
                self.endListenIsland(after: words.isEmpty ? 0.5 : 1.1)
                return
            }
            if words.isEmpty {
                self.model.heard = ""
                if self.model.activity == .listening { self.model.activity = .idle }
                if self.model.mode == .listen { Sounds.play(.away) }
                self.endListenIsland()
                self.scheduleCollapse() // the conversation went quiet: tuck away as usual
                return
            }
            // Auto-talk heard Shua's own answer coming out of the speakers: not a question. Listen once more for you.
            if self.autoListening, let said = self.model.turns.last?.reply, BargeIn.echo(heard: words, spoken: said) {
                Log.line("auto-talk: dropped Shua's own voice (\(words.split(separator: " ").count) words)")
                self.model.heard = ""; self.model.activity = .idle
                self.echoRetries += 1
                if self.echoRetries <= 2 { self.keepTalking() } else { self.endListenIsland(); self.scheduleCollapse() }
                return
            }
            self.autoListening = false; self.echoRetries = 0
            self.model.heard = ""
            // A spoken yes or no answers the question Shua is waiting on.
            if let c = self.model.turns.last?.confirm, let yes = SpokenAnswer.yesOrNo(words) { self.model.answer(c.id, yes); return }
            Sounds.play(.heard)
            self.ask(words, spoken: true)
        }
        voice.onSound = { Scorecard.shared.heardSpeech() }
        ears.spoken = { [weak self] in self?.model.turns.last?.reply ?? "" }
        ears.onLevel = { [weak self] level in self?.model.level = level; VoiceWave.shared.push(level) }
        ears.onWords = { [weak self] words in self?.model.heard = words }
        ears.onStart = { [weak self] mode in
            guard let self else { return }
            Log.line(mode == .barge ? "ears: you talked over Shua" : "ears: heard the name")
            self.collapseTimer?.cancel()
            if mode == .barge {
                if Driving.shared.active {
                    // Talking while Shua drives: the hands pause before their next step (nothing is stopped yet);
                    // what you say decides whether the job stops, changes or carries on.
                    self.talkWhileDriving = true
                    Driving.shared.hold()
                    self.voice.stopSpeaking()
                } else { self.model.stop() }
            }
            self.model.heard = ""
            self.startListenIsland()
            self.model.activity = .listening
        }
        ears.onDone = { [weak self] mode, words in
            guard let self else { return }
            self.model.heard = ""
            let drove = self.talkWhileDriving
            self.talkWhileDriving = false
            // Not for the hands after all (nothing said, a yes/no, Shua's own voice): they carry on. Otherwise the
            // running batch stops before its next step and what you said stops or steers the job.
            let forHands = !words.isEmpty && !(self.model.turns.last?.confirm != nil && SpokenAnswer.yesOrNo(words) != nil)
                && !(mode == .barge && self.model.turns.last.map { BargeIn.echo(heard: words, spoken: $0.reply) } == true)
            if drove { if forHands { Driving.shared.abort("the owner spoke to change the job") } else { Driving.shared.release() } }
            if self.model.activity == .listening { self.model.activity = .idle }
            if words.isEmpty {
                // Just the name: over to the usual listening (a chime, the wave, your question).
                if mode == .wake { self.talk() } else { self.endListenIsland(); self.scheduleCollapse() }
                return
            }
            if let c = self.model.turns.last?.confirm, let yes = SpokenAnswer.yesOrNo(words) { self.model.answer(c.id, yes); return }
            if mode == .barge {
                // What was gathered is, on a second look, Shua's own sentence: nothing was asked.
                if let said = self.model.turns.last?.reply, BargeIn.echo(heard: words, spoken: said) {
                    Log.line("ears: dropped Shua's own voice after a talk-over (\(words.split(separator: " ").count) words)")
                    self.talkOvers.append(Date())
                    self.endListenIsland(); self.scheduleCollapse()
                    return
                }
                self.talkOvers.append(Date())
            }
            Sounds.play(.heard)
            self.ask(words, spoken: true)
        }
        earsTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in Task { @MainActor in self?.updateEars() } }
        voice.onSpeaking = { [weak self] on in
            guard let self else { return }
            if on { self.model.activity = .speaking }
            else if self.model.activity == .speaking { self.model.activity = .idle; self.scheduleCollapse(); self.keepTalking() }
        }
    }

    // MARK: hold ⌃⌥ to talk

    private var holdTimer: DispatchWorkItem?
    private var holding = false

    /// Hold Control and Option together (nothing else) for a moment: Shua listens until you let go. A key pressed while
    /// they're down means you're using a shortcut (⌃⌥Space, ⌃⌥H, ⌃⌥←…), so it never starts, or it's dropped.
    private func watchHoldToTalk() {
        let flags: (NSEvent) -> Void = { [weak self] e in self?.modifiersChanged(e.modifierFlags); self?.dictateKey(e) }
        let key: (NSEvent) -> Void = { [weak self] e in
            self?.keyDuringHold()
            if e.type == .keyDown, !e.isARepeat { self?.workedElsewhere() }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { e in flags(e); return e }) { monitors.append(l) }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown], handler: key) { monitors.append(g) }
    }

    private func modifiersChanged(_ raw: NSEvent.ModifierFlags) {
        let mods = raw.intersection([.control, .option, .command, .shift])
        if mods == [.control, .option] && Prefs.shared.holdToTalk {
            guard holdTimer == nil, !holding else { return }
            Sounds.warm()
            voice.warm()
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
                self.model.holdingKeys = true
                self.voice.held = true
            }
            holdTimer = work
            // Long enough that ⌃⌥ plus a key (a shortcut) never starts listening; short enough to feel instant.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
        } else {
            holdTimer?.cancel(); holdTimer = nil
            guard holding else { return }
            holding = false
            model.holdingKeys = false
            // Let the recogniser catch the last word you said before the keys came up.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.voice.listening else { return }
                self.voice.finish()
            }
        }
    }

    private func keyDuringHold() {
        holdTimer?.cancel(); holdTimer = nil
        dictateTimer?.cancel(); dictateTimer = nil
    }

    /// Hold the right ⌥ Option key alone: what you say is typed into the field you're in (any app: Claude Code,
    /// Messages, a browser). Let go and Whisper's words are pasted. ⌥ used with a key (typing é, ⌥-arrow…) never starts.
    private func dictateKey(_ e: NSEvent) {
        guard Prefs.shared.dictate, e.keyCode == 61 else { return } // 61: right Option
        let mods = e.modifierFlags.intersection([.control, .option, .command, .shift])
        if mods == [.option] {
            guard dictateTimer == nil, !dictating, !voice.listening else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.dictateTimer = nil
                guard NSEvent.modifierFlags.intersection([.control, .option, .command, .shift]) == [.option] else { return }
                if self.model.activity == .speaking { self.voice.stopSpeaking() }
                self.dictating = true
                self.model.heard = ""
                let front = NSWorkspace.shared.frontmostApplication
                self.model.dictating = .init(app: front?.localizedName ?? "your app", icon: front?.icon)
                self.startListenIsland()
                self.model.activity = .listening
                self.voice.listen(patience: 60)
                guard self.voice.listening else { self.dictating = false; self.model.activity = .idle; self.endListenIsland(); return }
                self.voice.held = true
            }
            dictateTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        } else {
            dictateTimer?.cancel(); dictateTimer = nil
            guard dictating, voice.listening else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.dictating, self.voice.listening else { return }
                if !self.model.heard.isEmpty { withAnimation(Theme.snappy) { self.model.dictating?.phase = .refining } }
                self.voice.finish()
            }
        }
    }

    /// Shua speaks first: a reminder, a meeting heads-up, a finished background task. Shown in the notch (the panel
    /// opens if it's tucked away) and, unless you're mid-conversation or muted, said out loud.
    func nudge(_ text: String, detail: String? = nil) {
        Scorecard.shared.nudged(text + " " + (detail ?? ""))
        Log.line("nudge: \(text.prefix(80))")
        let busy = voice.listening || model.activity != .idle
        withAnimation(Theme.spring) {
            var turn = NotchModel.Turn(asked: "")
            turn.reply = detail.map { $0.isEmpty ? text : "\(text)\n\n\($0)" } ?? text
            turn.done = true
            if busy, let last = model.turns.popLast() { model.turns.append(turn); model.turns.append(last) } else { model.turns.append(turn) }
        }
        if model.locked { return } // the lock card shows its own; nothing speaks over a locked Mac
        // A Focus is on: the nudge waits quietly in the notch (peek ear glows), no sound, no popping open, no voice.
        if FocusWatch.shared.tint != nil {
            if model.mode == .rest { set(.peek); scheduleCollapse() }
            return
        }
        if model.mode == .rest { openPanel(.nudge) }
        Sounds.play(.arrive)
        guard !busy, Prefs.shared.speakNudges, !model.muted else { scheduleCollapse(); return }
        spokenTurn = true
        voice.speak(streaming: text + "\n")
        voice.flush()
    }

    /// Auto-talk: once Shua has answered out loud (or asked you something), it listens again by itself, so you can
    /// just keep talking. Five quiet seconds end the conversation.
    private func keepTalking() {
        if Scorecard.shared.running || noAutoTalk { return } // the scorecard asks by itself: never open the mic
        guard Prefs.shared.autoTalk, spokenTurn, !model.muted, !model.locked, let last = model.turns.last, last.done || last.confirm != nil else { return }
        // A beat after the last word: the end of Shua's own sentence is still in the room (and in the mic).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self, !self.voice.listening, !self.voice.speaking, !self.holding, self.model.activity == .idle || self.model.turns.last?.confirm != nil,
                  let last = self.model.turns.last, last.done || last.confirm != nil else { return }
            self.collapseTimer?.cancel()
            self.model.heard = ""
            self.ears.set(.off)
            self.autoListening = true
            self.model.activity = .listening
            self.voice.listen(patience: 5)
            if !self.voice.listening { self.model.activity = .idle } else { self.prefetchScreen() }
        }
    }


    func talk() {
        if holding { return } // the keys are down: letting go ends the turn
        if voice.listening { voice.finish(); return }
        if model.activity == .speaking { voice.stopSpeaking(); return }
        collapseTimer?.cancel()
        hoverTimer?.cancel()
        model.heard = ""
        ears.set(.off) // one listener on the mic at a time
        autoListening = false; echoRetries = 0
        talkOvers = []
        startListenIsland()
        model.activity = .listening
        voice.listen()
        if !voice.listening { model.activity = .idle; endListenIsland() } else { prefetchScreen() }
    }

    /// The Mac woke or unlocked: the time, battery and next meeting slide out of the notch for a few seconds.
    /// The unlock offer: it rides under the wake glance and waits a little longer than the glance alone would.
    private func show(_ offer: UnlockOffer) {
        guard !model.locked, model.activity == .idle, model.brief == nil, model.mode == .rest || model.wakeGlance else { return }
        withAnimation(Theme.island) { model.offer = offer }
        if model.mode == .rest { glanceOnWake(force: true) }
    }

    func glanceOnWake(force: Bool = false) {
        if model.wakeGlance && model.mode == .peek { return } // already showing (the offer opened it)
        guard Prefs.shared.peekOnWake || force || model.offer != nil, !model.locked, model.mode == .rest, model.activity == .idle, model.brief == nil,
              CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
        model.wakeGlance = true
        set(.peek)
        let shown = Date()
        func later() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.model.wakeGlance, self.model.mode == .peek else { return }
                // Stay while the pointer is on it; otherwise four seconds is enough.
                // An offer gets nine seconds to be read; unanswered, it just goes (and still counts for today).
                if Date().timeIntervalSince(shown) > (self.model.offer == nil ? 4.2 : 9) && !self.shapeRect(margin: 2).contains(NSEvent.mouseLocation) { self.model.offer = nil; self.set(.rest) } else { later() }
            }
        }
        later()
    }

    /// Summoned by voice: the notch eases out into the listening island (it stays put wherever the pointer is).
    private func startListenIsland() {
        VoiceWave.shared.reset()
        model.listenStarted = Date()
        if (model.mode == .rest || model.mode == .peek) && !model.locked { set(.listen) }
        Sounds.play(.listen)
    }

    /// Back into the notch, unless something else has taken over (the answer opened the panel, a new turn started).
    private func endListenIsland(after delay: Double = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.model.mode == .listen, !self.voice.listening else { return }
            self.model.dictating = nil
            self.model.heard = ""
            self.model.listenStarted = nil
            self.set(.rest)
        }
    }

    /// Start capturing the screen the moment you start talking: by the time you finish, it's ready.
    private func prefetchScreen() {
        guard model.eye, !model.locked else { prefetched = nil; return }
        let actions = self.actions
        let screen = NSScreen.main ?? self.screen
        // Eyes on as you start talking: the stream is running by the time Shua acts, and its frames feed each look.
        prefetched = (Date(), Task { @MainActor in
            await Driving.shared.watch(on: screen)
            return (await actions.act("look", ["summary": false]))["image"] as? String
        })
    }

    func ask(_ text: String, spoken: Bool, panel showPanel: Bool = true) {
        // Said or typed while Shua is in the middle of doing something: "stop" ends it, anything else steers it.
        let working = model.turns.last.map { !$0.done && (!$0.steps.isEmpty || $0.step != nil || $0.plan != nil || Driving.shared.active) } ?? false
        switch Steer.kind(text, running: working) {
        case .stop:
            Log.line("steer: stop")
            model.stop(); Feedback.land(); endListenIsland(after: 0.2); scheduleCollapse()
            return
        case .steer where QuickCommand.parse(text) == nil:
            Log.line("steer: adjusting the running turn (\(text.count) chars)")
            Feedback.tap()
            askBrain(text, spoken: spoken, panel: showPanel, steering: model.turns.last?.asked)
            return
        default: break
        }
        // Instant commands (music, volume, timers, opening an app…) run right here, with no trip to Claude.
        if model.attachments.isEmpty, let quick = QuickCommand.parse(text), QuickRunner.local(quick), !model.locked || QuickRunner.allowedLocked(quick) {
            let started = Date()
            collapseTimer?.cancel()
            voice.stopSpeaking()
            Task { @MainActor in
                self.runningQuick = true
                let result = await QuickRunner.run(quick, timer: { [weak self] s, l in self?.startTimer(s, l) ?? "" },
                                                   remind: { [weak self] t, at in self?.proactive.add(t, at: at) ?? "" })
                self.runningQuick = false
                let sheet = self.orbSheet
                self.orbSheet = nil
                guard let done = result else {
                    Log.line("quick: \(quick) not handled, asking the brain")
                    self.askBrain(text, spoken: spoken, panel: showPanel)
                    return
                }
                let ms = Int(Date().timeIntervalSince(started) * 1000)
                Log.line("quick: \(quick) → \(done) in \(ms) ms")
                SpeedLog.shared.add(quick: ms)
                var turn = NotchModel.Turn(asked: text, spoken: spoken)
                turn.reply = done; turn.done = true; turn.ms = ms; turn.onLock = self.model.locked
                if let sheet { turn.cards = [sheet] }
                withAnimation(Theme.spring) { self.model.turns.append(turn) }
                if self.model.turns.count > 30 { self.model.turns.removeFirst(self.model.turns.count - 30) }
                self.model.activity = .idle
                self.endListenIsland(after: 0.2)
                if Prefs.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
                if spoken && !self.model.muted && QuickRunner.speaks(quick) {
                    self.spokenTurn = false // a quick answer doesn't start a conversation
                    self.voice.speak(streaming: done + "\n"); self.voice.flush()
                } else {
                    if spoken { NSSound(named: "Tink")?.play() }
                    self.scheduleCollapse()
                }
            }
            return
        }
        askBrain(text, spoken: spoken, panel: showPanel)
    }

    private func askBrain(_ text: String, spoken: Bool, panel showPanel: Bool = true, steering: String? = nil) {
        collapseTimer?.cancel()
        voice.stopSpeaking()
        spokenTurn = spoken
        let locked = model.locked
        if model.mode != .open && !locked && showPanel {
            if WorkAware.opensChat(spoken: spoken, minimal: Prefs.shared.minimalVoice, muted: model.muted) { openPanel(spoken ? .spokenAsk : .youOpenedIt) }
            else { stayMinimal() }
        }
        let selection = locked ? "" : (Selection.read()?.text ?? "")
        let files = locked ? [] : model.attachments.map(\.path)
        if !files.isEmpty { withAnimation(Theme.spring) { model.attachments = []; model.grab = nil } }
        let looking = model.eye && !locked
        if looking { let screen = NSScreen.main ?? self.screen; Task { @MainActor in await Driving.shared.watch(on: screen) } }
        withAnimation(Theme.spring) {
            flushReply() // nothing from the last answer may land in the new one
            var turn = NotchModel.Turn(asked: text, spoken: spoken, looked: looking)
            turn.onLock = locked
            turn.steered = steering != nil
            model.turns.append(turn)
            if model.turns.count > 30 { model.turns.removeFirst(model.turns.count - 30) }
        }
        model.activity = .thinking(looking ? "Looking at your screen" : "Thinking")
        GhostHands.shared.beginTask()
        // The clock starts when you ask, so the screen capture counts toward every time shown.
        askedAt = Date()
        SpeedLog.shared.begin(ask: text)
        Task {
            var image: String?
            if looking {
                if let early = self.prefetched, Date().timeIntervalSince(early.at) < 20 {
                    image = await early.image.value
                }
                if image == nil {
                    let look = await actions.act("look", ["summary": false])
                    image = look["image"] as? String
                }
            }
            self.prefetched = nil
            SpeedLog.shared.sent()
            self.firstWordSeen = false
            self.ackSpoken = false
            brain.ask(text, image: image, voice: spoken, locked: locked, recent: locked ? "" : Activity.shared.summary(), selection: selection, files: files, steering: steering) { [weak self] event in self?.handle(event) }
        }
    }

    // Words arrive in many small pieces, often several per frame. Each change to the model redraws the whole notch,
    // so pieces are gathered and applied about 10 times a second (each one redraws the whole notch); the letter-by-letter reveal smooths the rest.
    private var replyBuffer = ""
    private var replyFlush: DispatchWorkItem?
    private var writingOff: DispatchWorkItem?

    func feed(_ text: String) {
        guard let i = model.turns.indices.last else { return }
        if model.turns[i].reply.isEmpty && replyBuffer.isEmpty {
            // The first words show at once.
            model.turns[i].reply = text
            if model.turns[i].step != nil { model.turns[i].step = nil }
            return
        }
        replyBuffer += text
        guard replyFlush == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.flushReply() }
        replyFlush = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    /// Put any gathered words into the answer now (before anything reads or ends it).
    func flushReply() {
        replyFlush?.cancel(); replyFlush = nil
        guard !replyBuffer.isEmpty else { return }
        let text = replyBuffer
        replyBuffer = ""
        guard let i = model.turns.indices.last else { return }
        model.turns[i].reply += text
        if !model.writing { model.writing = true }
        writingOff?.cancel()
        let off = DispatchWorkItem { [weak self] in if self?.model.writing == true { self?.model.writing = false } }
        writingOff = off
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: off)
        if model.turns[i].step != nil { model.turns[i].step = nil }
    }

    private func handle(_ event: Brain.Event) {
        if case .delta = event {} else { flushReply() }
        guard let i = model.turns.indices.last else { return }
        let speak = spokenTurn && !model.muted
        switch event {
        case .step:
            SpeedLog.shared.firstEvent()
        case .route(let tier, let model):
            self.model.turns[i].tier = tier
            Log.line("route: \(tier) on \(model)")
        case .timing(let name, let ms, let ok):
            SpeedLog.shared.toolEnd(name, ms: ms, ok: ok)
        case .source(let kind, let value):
            guard let k = Source.Kind(rawValue: kind), !value.isEmpty, model.turns[i].sources.count < 10 else { break }
            let s = Source(kind: k, value: value)
            if !model.turns[i].sources.contains(where: { $0.id == s.id }) { withAnimation(Theme.liquid) { model.turns[i].sources.append(s) } }
        case .delta(let text):
            Scorecard.shared.sawText()
            if !firstWordSeen {
                firstWordSeen = true
                let ms = Int(Date().timeIntervalSince(askedAt) * 1000)
                SpeedLog.shared.add(firstWord: ms)
                SpeedLog.shared.word()
                Log.line("speed: first word in \(ms) ms")
            }
            feed(text)
            if speak { voice.speak(streaming: text) } else if model.activity != .speaking, model.activity != .thinking("Answering") { model.activity = .thinking("Answering") }
        case .tool(let name, _) where name == "progress":
            break // its label arrives with the call itself (onProgress)
        case .tool(let name, let label):
            SpeedLog.shared.toolStart(name)
            // A tool before any words: say what's happening right away, so a spoken question is never met with silence.
            if speak, model.turns[i].reply.isEmpty, !ackSpoken, !["show", "remember", "forget", "progress", "account"].contains(name) {
                ackSpoken = true
                voice.speak(streaming: label + ".\n")
            }
            if model.turns[i].steps.last != label { model.turns[i].steps.append(label) }
            // The backup login takes up to a minute to warm: say so, so a spoken question isn't met with silence.
            if name == "account" && speak { voice.speak(streaming: "One sec, I'm switching to your backup account.\n") }
            model.turns[i].step = label
            // A new step after words: start the next part of the reply on its own line.
            if !model.turns[i].reply.isEmpty && !model.turns[i].reply.hasSuffix("\n") { model.turns[i].reply += "\n\n" }
            if !voice.speaking { model.activity = .thinking(label) }
        case .plan(let id, let title, let steps):
            withAnimation(Theme.liquid) {
                model.turns[i].plan = PlanEdit(steps); model.turns[i].planID = id; model.turns[i].planTitle = title; model.turns[i].planLocked = false
            }
            model.activity = .thinking("Here's the plan")
            comeBack()
            if model.mode != .open { openPanel(.card) }
            // Untouched, it starts by itself: a plan is a look ahead, not a question (anything risky still asks).
            planWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.decidePlan(true) }
            planWork = work
            model.planDeadline = Date().addingTimeInterval(PlanEdit.countdown)
            DispatchQueue.main.asyncAfter(deadline: .now() + PlanEdit.countdown, execute: work)
        case .opinion(let id, let risk, let note):
            guard model.turns[i].confirm?.id == id else { break }
            withAnimation(Theme.liquid) { model.turns[i].confirm?.opinion = .init(risk: risk, note: note) }
        case .lesson(let rule):
            withAnimation(Theme.liquid) { model.turns[i].lesson = rule }
        case .confirm(let id, let reason, let detail):
            model.turns[i].confirm = .init(id: id, reason: reason, detail: detail)
            Driving.shared.waitingForYes(reason)
            model.activity = .thinking("Waiting for your OK")
            comeBack()
            if model.mode != .open { openPanel(.confirm) }
            if speak { voice.speak(streaming: "Before I \(reason), can I go ahead?\n") }
        case .done(let ms, _):
            comeBack()
            Driving.shared.end()
            Driving.shared.unwatch()
            model.turns[i].done = true
            model.turns[i].step = nil
            model.turns[i].ms = ms
            // Links Shua wrote in its answer join the trail, named, replacing the bare address if it read that page.
            for link in Source.links(in: model.turns[i].reply) {
                if let at = model.turns[i].sources.firstIndex(where: { $0.id == link.id }) { model.turns[i].sources[at].title = link.title }
                else if model.turns[i].sources.count < 10 { withAnimation(Theme.liquid) { model.turns[i].sources.append(link) } }
            }
            SpeedLog.shared.add(answer: Int(Date().timeIntervalSince(askedAt) * 1000))
            SpeedLog.shared.finish(brainMs: ms, failed: false)
            if !model.guest { ChatHistory.shared.add(model.turns[i]); TrophyCase.shared.asked() }
            if !speak { Sounds.play(.done) } // a spoken answer is its own "done"
            flash(.happy)
            if speak { voice.flush() }
            if !voice.speaking { model.activity = .idle; scheduleCollapse(); keepTalking() }
        case .error(let message):
            comeBack()
            Driving.shared.unwatch()
            model.turns[i].failed = message
            model.turns[i].done = true
            flash(.sorry)
            ChatHistory.shared.add(model.turns[i])
            model.turns[i].step = nil
            Log.line("turn failed: \(message.prefix(160))")
            SpeedLog.shared.finish(brainMs: nil, failed: true)
            Sounds.play(.error)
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
        // While the player is on screen, read it again every 4 s: a scrub in Music itself, buffering or AirPlay lag
        // don't always send a notification, and the scrubber would drift.
        Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.frozen, self.model.playing?.playing == true, self.model.mode == .peek || self.model.mode == .open else { return }
                self.refreshMusic()
            }
        }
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
            var found = await Task.detached { SparkHands.nowPlaying() }.value
            // Nothing playing in Music or Spotify: a video in the browser counts too.
            if Glances.on("browserPlaying"), found?["playing"] as? Bool != true, let tab = await Task.detached(operation: { SparkHands.browserPlaying() }).value,
               found == nil || tab["playing"] as? Bool == true { found = tab }
            let now = found
            guard let now else { withAnimation(Theme.spring) { model.playing = nil }; return }
            let title = now["title"] as? String ?? "", artist = now["artist"] as? String ?? ""
            let sameTrack = model.playing?.title == title && model.playing?.artist == artist
            var art: NSImage? = sameTrack ? model.playing?.art : nil
            let readAt = (now["readAt"] as? Double).map(Date.init(timeIntervalSinceReferenceDate:)) ?? Date()
            if art == nil, let raw = now["art"] as? String, !raw.isEmpty {
                if raw.hasPrefix("data:"), let comma = raw.firstIndex(of: ","), let data = Data(base64Encoded: String(raw[raw.index(after: comma)...])) {
                    art = NSImage(data: data)
                } else if let url = URL(string: raw), let (data, _) = try? await URLSession.shared.data(from: url) {
                    art = NSImage(data: data)
                }
            }
            if art == nil, now["app"] as? String == "Music", let url = await SparkHands.catalogCover(title: title, artist: artist),
               let (data, _) = try? await URLSession.shared.data(from: url) {
                art = NSImage(data: data)
            }
            var playing = NotchModel.Playing(title: title, artist: artist, app: now["app"] as? String ?? "",
                                             playing: now["playing"] as? Bool ?? false, art: art)
            playing.stamp = readAt
            playing.tint = sameTrack && model.playing?.art != nil ? model.playing!.tint : art.map(Theme.tint(of:)) ?? Theme.accent
            playing.position = now["position"] as? Double ?? 0
            playing.duration = now["duration"] as? Double ?? 0
            if !sameTrack { model.loved = false; if playing.playing { Glances.shared.song(title, artist) } }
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
        add("Type to Shua   ⌥Space") { [weak self] in self?.toggle() }
        let guide = ClosureItem(title: "Guide me (I click, Shua points)", key: "") { Guide.on.toggle() }
        guide.state = Guide.on ? .on : .off
        menu.addItem(guide)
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

@MainActor
extension NotchController {
    // MARK: the drop shelf

    /// Shua's own actions on the dropped files: what to ask the brain (the files go along).
    private static let shelfAsks: [String: String] = [
        "summarize": "Summarize these files: the gist, then anything I need to act on.",
        "explain": "Explain what this is and how it works, simply.",
        "review": "Review this code: real bugs first, then the one improvement most worth making.",
        "chart": "Chart this data: show a stats card with the key numbers and say what stands out.",
        "rename": "Read these files and rename each one to a clear, specific name from what's inside (keep the extension and folder). Tell me the old and new names.",
        "tidy": "Tidy this folder: show me a plan card grouping its files into sensible subfolders, and do it once I say yes.",
        "describe": "What is this file? Say in a sentence or two, and what's useful to do with it.",
    ]

    func runFileAction(_ action: FileAction) {
        let files = model.attachments
        guard !files.isEmpty else { return }
        guard action.local else {
            ask(Self.shelfAsks[action.id] ?? action.title, spoken: false)
            return
        }
        let job = NotchModel.ShelfJob(title: action.title, symbol: action.symbol)
        withAnimation(Theme.spring) { model.shelfJobs.append(job) }
        let id = job.id
        Log.line("shelf: \(action.id) on \(files.count) file(s)")
        Task { [weak self] in
            let outcome = await FileWorks.run(action.id, files.map(\.path)) { p in
                Task { @MainActor in
                    guard let self, let i = self.model.shelfJobs.firstIndex(where: { $0.id == id }) else { return }
                    self.model.shelfJobs[i].progress = p
                }
            }
            guard let self, let i = self.model.shelfJobs.firstIndex(where: { $0.id == id }) else { return }
            withAnimation(Theme.spring) {
                self.model.shelfJobs[i].running = false
                self.model.shelfJobs[i].ok = outcome.ok
                self.model.shelfJobs[i].message = outcome.message
                self.model.shelfJobs[i].outputs = outcome.outputs.map { URL(fileURLWithPath: $0) }
            }
            Log.line("shelf: \(action.id) → \(outcome.ok ? "ok" : "failed"): \(outcome.message.prefix(120))")
            if Prefs.shared.haptics { NSHapticFeedbackManager.defaultPerformer.perform(outcome.ok ? .levelChange : .generic, performanceTime: .now) }
            self.collapseTimer?.cancel()
        }
    }
}
