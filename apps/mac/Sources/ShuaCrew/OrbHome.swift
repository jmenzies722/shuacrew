import AppKit
import Combine
import SwiftUI

/// Shua's home on the desktop (owner, 2026-12-15: "everything in the computer, not the notch"): a small glass orb you
/// can drag anywhere, always there. Click it for a chat panel beside it (type, or tap the mic); hold ⌃⌥ to talk
/// anytime. While it's on, nothing drops down from the notch: answers, cards, confirms and the music live here or
/// nowhere. `shua.orbHome`, on by default. Both windows are left out of screen captures.
@MainActor
final class OrbHome: ObservableObject {
    static let shared = OrbHome()
    static let key = "shua.orbHome"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    private static let originKey = "shua.orbHome.origin"
    static let orbSide: CGFloat = 58

    @Published var chatOpen = false
    /// The orb sits on the right half of the screen: the chat opens to its left.
    @Published var onRight = true
    private(set) weak var model: NotchModel?
    private var orbPanel: NSPanel?
    private var chatPanel: ChatPanel?
    private var captionPanel: NSPanel?
    /// What the caption beside the orb shows: your words live while you talk, then the final reading (Whisper's).
    @Published var caption = ""
    /// The caption's words are final (you stopped talking and this is what Shua is answering).
    @Published var captionFinal = false
    /// What Shua is doing right now, shown in the caption while it works (owner, 2026-12-15: "always see it thinking,
    /// not just waiting"): the brain's current step ("Searching the web"), or what it's saying. Nil when it's not working.
    @Published var working: String?
    /// The step count of the job in hand, for "Step 3".
    @Published var workStep = 0
    static let captionSize = CGSize(width: 400, height: 132)
    private var bag = Set<AnyCancellable>()
    private var snapshotRun: Bool { ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] != nil }

    func start(_ model: NotchModel) {
        self.model = model
        guard Self.enabled else { return }
        let p = orbPanel ?? makeOrbPanel(model)
        p.setFrameOrigin(savedOrigin(for: p.frame.size))
        onRight = p.frame.midX > (p.screen ?? NSScreen.main)?.frame.midX ?? 0
        p.orderFrontRegardless()
        watchVoice(model)
    }

    func stop() {
        hideCaption()
        hideChat()
        orbPanel?.orderOut(nil)
    }

    /// Settings turned it on or off.
    func apply() {
        guard let model else { return }
        if Self.enabled { start(model) } else { stop() }
    }

    // MARK: chat

    func toggleChat() { chatOpen ? hideChat() : showChat(focus: true) }

    /// `focus`: you opened it (click, ⌥Space) and get the keyboard. Shua's own openings (an answer card, a confirm)
    /// show it without taking keys from the app you're in.
    func showChat(focus: Bool) {
        guard let model, Self.enabled else { return }
        let c = chatPanel ?? makeChatPanel(model)
        place(c)
        if !chatOpen {
            c.alphaValue = 0
            c.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.16; c.animator().alphaValue = 1 }
        }
        withAnimation(Theme.spring) { chatOpen = true }
        hideCaption()
        if focus { c.makeKey() }
    }

    func hideChat() {
        guard chatOpen, let c = chatPanel else { chatOpen = false; return }
        withAnimation(Theme.spring) { chatOpen = false }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.14; c.animator().alphaValue = 0 }, completionHandler: { c.orderOut(nil) })
    }

    /// While Shua's hands are working, the orb lets clicks through and the chat steps aside, so neither is ever
    /// under a click Shua meant for an app.
    private var chatWasOpen = false
    /// The home orb's centre on screen (AppKit coordinates), when it's showing: the working orb flies out from here
    /// and back.
    var homeCenter: NSPoint? {
        guard let p = orbPanel, p.isVisible, p.alphaValue > 0.05 else { return nil }
        return NSPoint(x: p.frame.midX, y: p.frame.midY)
    }

    func driving(_ on: Bool) {
        orbPanel?.ignoresMouseEvents = on
        // Shua has gone out to work: home dims to a faint outline of itself until it's back.
        if let p = orbPanel, p.isVisible {
            NSAnimationContext.runAnimationGroup { $0.duration = on ? 0.2 : 0.45; p.animator().alphaValue = on ? 0.22 : 1 }
        }
        if on {
            chatWasOpen = chatOpen
            if chatOpen, let c = chatPanel { c.orderOut(nil); chatOpen = false }
        } else if chatWasOpen {
            chatWasOpen = false
            showChat(focus: false)
        }
    }

    // MARK: caption: see your words while you talk

    private var watching = false
    private var turnAtListen: UUID?
    private var hideTimer: DispatchWorkItem?

    /// With the notch quiet, the wave and your words show beside the orb: live while you talk (Apple's recognizer),
    /// then the final reading Shua acts on (Whisper's, when it's installed) for a moment before it fades.
    private func watchVoice(_ model: NotchModel) {
        guard !watching else { return }
        watching = true
        model.$activity.removeDuplicates().receive(on: RunLoop.main).sink { [weak self, weak model] a in
            guard let self, let model, Self.enabled else { return }
            if a == .listening {
                self.hideTimer?.cancel()
                self.turnAtListen = model.turns.last?.id
                self.caption = ""
                self.captionFinal = false
                if !self.chatOpen { self.showCaption() }
            } else if self.captionPanel?.isVisible == true, !self.captionFinal {
                // You stopped: wait a beat for the final reading to become the new question, show it, then fade.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak model] in
                    guard let self, let model, model.activity != .listening else { return }
                    if let t = model.turns.last, t.id != self.turnAtListen, !t.asked.isEmpty { self.caption = t.asked }
                    if self.caption.isEmpty { self.hideCaption(); return }
                    withAnimation(Theme.spring) { self.captionFinal = true }
                    // Your words stay a moment, then the caption turns into what Shua is doing (or fades if it's done).
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                        guard let self, self.captionFinal else { return }
                        if self.working != nil { withAnimation(Theme.spring) { self.captionFinal = false } } else { self.hideCaption(after: 1.2) }
                    }
                }
            }
            self.updateWork()
        }.store(in: &bag)
        model.$turns.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateWork() }
        }.store(in: &bag)
        model.$heard.receive(on: RunLoop.main).sink { [weak self, weak model] words in
            guard let self, let model, model.activity == .listening, !words.isEmpty else { return }
            self.caption = words
        }.store(in: &bag)
    }

    /// Keeps the caption in step with the work: the current step while Shua thinks or acts, its words while it
    /// speaks, "Done" for a moment after. The chat, when open, shows all this itself, so the caption stays away.
    private func updateWork() {
        guard let model, Self.enabled else { return }
        let turn = model.turns.last
        var now: String?
        switch model.activity {
        case .thinking(let label):
            if let step = turn?.step, !step.isEmpty { now = step } else { now = label.isEmpty ? "Thinking" : label }
        case .speaking:
            let said = turn?.reply.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            now = said.isEmpty ? "Answering" : said
        case .idle, .listening:
            now = nil
        }
        let steps = turn?.steps.count ?? 0
        if workStep != steps { workStep = steps }
        if let now {
            if working != now { withAnimation(.easeOut(duration: 0.2)) { working = now } }
            guard !chatOpen, model.activity != .listening else { return }
            hideTimer?.cancel()
            if !captionFinal { showCaption() }
        } else if working != nil {
            withAnimation(Theme.spring) { working = nil }
            if model.activity == .idle, !captionFinal, !chatOpen, captionPanel?.isVisible == true { hideCaption(after: 1.3) }
        }
    }

    func showCaption() {
        guard let model else { return }
        let c = captionPanel ?? makeCaptionPanel(model)
        placeCaption(c)
        if !c.isVisible {
            c.alphaValue = 0
            c.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.14; c.animator().alphaValue = 1 }
        }
    }

    func hideCaption(after delay: Double = 0) {
        hideTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let c = self?.captionPanel, c.isVisible else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; c.animator().alphaValue = 0 }, completionHandler: { c.orderOut(nil) })
        }
        hideTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func makeCaptionPanel(_ model: NotchModel) -> NSPanel {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: Self.captionSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.sharingType = snapshotRun ? .readOnly : .none
        let host = NSHostingView(rootView: OrbCaption(m: model, home: self).environment(\.colorScheme, .dark))
        host.frame = NSRect(origin: .zero, size: Self.captionSize)
        p.contentView = host
        captionPanel = p
        return p
    }

    /// Level with the orb, on the side towards the middle of the screen.
    private func placeCaption(_ c: NSPanel) {
        guard let orb = orbPanel?.frame, let screen = orbPanel?.screen ?? NSScreen.main else { return }
        let v = screen.visibleFrame, s = Self.captionSize
        let x = onRight ? orb.minX - s.width - 8 : orb.maxX + 8
        let y = orb.midY - s.height / 2
        c.setFrameOrigin(CGPoint(x: min(max(x, v.minX + 6), v.maxX - s.width - 6), y: min(max(y, v.minY + 6), v.maxY - s.height - 6)))
    }

    // MARK: dragging

    private var grab: CGPoint?
    func dragChanged() {
        guard let p = orbPanel else { return }
        let mouse = NSEvent.mouseLocation
        if grab == nil { grab = CGPoint(x: mouse.x - p.frame.minX, y: mouse.y - p.frame.minY) }
        guard let grab else { return }
        p.setFrameOrigin(CGPoint(x: mouse.x - grab.x, y: mouse.y - grab.y))
        if chatOpen, let c = chatPanel { place(c) }
        if let c = captionPanel, c.isVisible { placeCaption(c) }
    }

    func dragEnded() {
        grab = nil
        guard let p = orbPanel, let screen = p.screen ?? NSScreen.main else { return }
        let v = screen.visibleFrame
        let o = CGPoint(x: min(max(p.frame.minX, v.minX + 4), v.maxX - p.frame.width - 4),
                        y: min(max(p.frame.minY, v.minY + 4), v.maxY - p.frame.height - 4))
        p.setFrameOrigin(o)
        withAnimation(Theme.spring) { onRight = p.frame.midX > screen.frame.midX }
        UserDefaults.standard.set("\(Int(o.x)),\(Int(o.y))", forKey: Self.originKey)
        if chatOpen, let c = chatPanel { place(c) }
    }

    private func savedOrigin(for size: CGSize) -> CGPoint {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let v = screen.visibleFrame
        if let s = UserDefaults.standard.string(forKey: Self.originKey)?.split(separator: ","), s.count == 2,
           let x = Double(s[0]), let y = Double(s[1]), NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -2, dy: -2).contains(CGPoint(x: x + size.width / 2, y: y + size.height / 2)) }) {
            return CGPoint(x: x, y: y)
        }
        // First time: the right edge, a little below the middle.
        return CGPoint(x: v.maxX - size.width - 18, y: v.minY + v.height * 0.32)
    }

    // MARK: windows

    private func makeOrbPanel(_ model: NotchModel) -> NSPanel {
        let size = CGSize(width: Self.orbSide, height: Self.orbSide)
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.sharingType = snapshotRun ? .readOnly : .none
        let host = NSHostingView(rootView: HomeOrbView(m: model, home: self))
        host.frame = NSRect(origin: .zero, size: size)
        p.contentView = host
        orbPanel = p
        return p
    }

    private func makeChatPanel(_ model: NotchModel) -> ChatPanel {
        let c = ChatPanel(contentRect: NSRect(origin: .zero, size: ChatPanel.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        c.level = .floating
        c.isOpaque = false
        c.backgroundColor = .clear
        c.hasShadow = true
        c.hidesOnDeactivate = false
        c.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        c.sharingType = snapshotRun ? .readOnly : .none
        c.onEscape = { [weak self] in self?.hideChat() }
        let host = NSHostingView(rootView: OrbChat(m: model, home: self).environment(\.colorScheme, .dark))
        host.frame = NSRect(origin: .zero, size: ChatPanel.size)
        c.contentView = host
        chatPanel = c
        return c
    }

    /// Beside the orb, towards the middle of the screen, kept on screen.
    private func place(_ c: NSPanel) {
        guard let orb = orbPanel?.frame, let screen = orbPanel?.screen ?? NSScreen.main else { return }
        let v = screen.visibleFrame, s = ChatPanel.size
        let x = onRight ? orb.minX - s.width - 10 : orb.maxX + 10
        let y = orb.midY - s.height * 0.62
        c.setFrameOrigin(CGPoint(x: min(max(x, v.minX + 6), v.maxX - s.width - 6), y: min(max(y, v.minY + 6), v.maxY - s.height - 6)))
    }

    /// Snapshot runs only: the orb and its chat, as they are.
    var windowNumbers: (orb: CGWindowID?, chat: CGWindowID?, caption: CGWindowID?) {
        (orbPanel.map { CGWindowID($0.windowNumber) }, chatPanel.map { CGWindowID($0.windowNumber) }, captionPanel.map { CGWindowID($0.windowNumber) })
    }
}

/// A floating panel that can take the keyboard (for the field) without making ShuaCrew the active app.
final class ChatPanel: NSPanel {
    static let size = CGSize(width: 420, height: 580)
    var onEscape: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

// MARK: views

/// The orb: a glass drop with Shua's eyes in it. Listening shows bars, thinking a turning ring, talking makes it
/// breathe with the voice. Click: chat. Drag: move it.
struct HomeOrbView: View {
    @ObservedObject var m: NotchModel
    @ObservedObject var home: OrbHome
    @State private var hover = false
    @State private var dragging = false
    @Namespace private var space

    private var tint: Color {
        switch m.activity {
        case .listening: return Color(red: 0.35, green: 0.62, blue: 1.0)
        case .speaking: return Theme.accent
        case .idle: return home.chatOpen ? Theme.accent : Color(red: 0.42, green: 0.48, blue: 0.95)
        default: return Color(red: 0.55, green: 0.45, blue: 1.0)
        }
    }
    private var state: OrbModel.State {
        switch m.activity {
        case .listening: return .listening
        case .idle, .speaking: return .idle
        default: return .acting
        }
    }

    var body: some View {
        let speak = m.activity == .speaking ? CGFloat(m.level) : 0
        ZStack {
            OrbSphere(state: state, tint: tint, glassID: "home", space: space)
                .frame(width: 40, height: 40)
            if state == .idle {
                ShuaFace(activity: m.activity, level: m.level, size: 15, mood: m.mood, lookX: m.lookX)
                    .allowsHitTesting(false)
            }
        }
        .scaleEffect((hover ? 1.08 : 1) * (dragging ? 1.12 : 1) * (1 + speak * 0.12))
        .animation(Theme.spring, value: hover)
        .animation(.easeOut(duration: 0.08), value: speak)
        .frame(width: OrbHome.orbSide, height: OrbHome.orbSide)
        .contentShape(Circle())
        .onHover { hover = $0 }
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { _ in dragging = true; home.dragChanged() }
                .onEnded { _ in dragging = false; home.dragEnded() }
        )
        .simultaneousGesture(TapGesture().onEnded { home.toggleChat(); Feedback.tap() })
        .help("Shua: click to chat, drag to move, hold ⌃⌥ to talk")
    }
}

/// The chat beside the orb. One piece of dark glass lit softly from the top: a slim header (Shua, a live status dot,
/// quiet buttons), the conversation as a real chat (your words in accent bubbles on the right, Shua's answers on the
/// left), and one bar to type or talk. Empty, it greets you instead of offering shortcuts.
struct OrbChat: View {
    @ObservedObject var m: NotchModel
    @ObservedObject var home: OrbHome
    private let radius: CGFloat = 28

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                if m.showClips {
                    ClipboardPanel(m: m).padding(14)
                } else if m.turns.isEmpty {
                    empty.transition(.opacity)
                } else {
                    talk.transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
            .animation(Theme.spring, value: m.turns.isEmpty)
            if !m.attachments.isEmpty {
                Attachments(m: m).frame(height: 24).padding(.horizontal, 16)
            }
            InputBar(m: m).padding(.horizontal, 12).padding(.bottom, 12).padding(.top, 6)
        }
        .frame(width: ChatPanel.size.width, height: ChatPanel.size.height)
        .background { chrome }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay {
            // A hairline rim, brighter along the top like light catching an edge.
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.05), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8)
                .allowsHitTesting(false)
        }
    }

    private var working: Bool { m.activity != .idle }

    @ViewBuilder private var chrome: some View {
        ZStack {
            if #available(macOS 26, *), GlassSurface<Capsule>.liquid {
                Color.black.opacity(0.42)
                Color.clear.glassEffect(.regular.tint(Color(red: 0.05, green: 0.055, blue: 0.08).opacity(0.6)), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            } else {
                Color(red: 0.065, green: 0.07, blue: 0.09).opacity(0.97)
            }
            // Soft light from behind Shua's face, stronger while it works.
            RadialGradient(colors: [Theme.accent.opacity(working ? 0.26 : 0.14), .clear], center: UnitPoint(x: 0.12, y: 0), startRadius: 0, endRadius: 260)
                .animation(.easeInOut(duration: 0.6), value: working)
                .allowsHitTesting(false)
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle().fill(Color.black.opacity(0.55))
                Circle().strokeBorder(Theme.accent.opacity(working ? 0.7 : 0.25), lineWidth: 1)
                ShuaFace(activity: m.activity, level: m.level, size: 17, mood: m.mood, lookX: m.lookX)
            }
            .frame(width: 34, height: 34)
            .shadow(color: Theme.accent.opacity(working ? 0.5 : 0.15), radius: working ? 10 : 4)
            VStack(alignment: .leading, spacing: 2) {
                Text("Shua").font(Theme.font(14.5, .semibold)).foregroundStyle(.white)
                HStack(spacing: 5) {
                    Circle().fill(dot).frame(width: 6, height: 6).shadow(color: dot.opacity(0.8), radius: 3)
                    Text(status).font(Theme.font(11.5, .medium)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                if working && m.activity != .listening {
                    IconButton(symbol: "stop.fill", help: "Stop (or press Esc twice)", tint: .red) { m.stop() }
                        .transition(.scale.combined(with: .opacity))
                }
                IconButton(symbol: m.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", help: m.muted ? "Turn Shua's voice on" : "Mute Shua's voice", tint: m.muted ? Theme.dim : .white.opacity(0.8)) {
                    withAnimation(Theme.spring) { m.muted.toggle() }
                }
                MoreMenu(m: m)
                IconButton(symbol: "xmark", help: "Close (Esc)") { home.hideChat() }
            }
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.top, 14).padding(.bottom, 10)
        .animation(Theme.spring, value: working)
    }

    private var dot: Color {
        switch m.activity {
        case .idle: return Color(red: 0.3, green: 0.85, blue: 0.5)
        case .listening: return Color(red: 0.4, green: 0.65, blue: 1)
        case .speaking: return Theme.accent
        default: return Color(red: 1, green: 0.75, blue: 0.3)
        }
    }

    private var status: String {
        switch m.activity {
        case .idle: return Guide.on ? "Guide mode · I point, you click" : "Ready"
        case .listening: return m.heard.isEmpty ? "Listening…" : "Listening"
        case .speaking: return "Talking · talk over me to cut in"
        default: return m.statusLine
        }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        let part = h < 5 ? "Up late" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
        let first = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? part : "\(part), \(first)"
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack {
                Circle().fill(RadialGradient(colors: [Theme.accent.opacity(0.35), .clear], center: .center, startRadius: 2, endRadius: 60))
                    .frame(width: 120, height: 120)
                Circle().fill(Color.black.opacity(0.6)).frame(width: 64, height: 64)
                    .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 1))
                ShuaFace(activity: m.activity, level: m.level, size: 30, mood: m.mood, lookX: 0)
            }
            Text(greeting).font(Theme.font(20, .semibold)).foregroundStyle(.white)
            Text("Ask me anything, or hold ⌃⌥ and talk.\nI can use your apps and walk you through things.")
                .font(Theme.font(13)).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center).lineSpacing(3)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
    }

    private var talk: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(m.turns) { turn in TurnView(turn: turn, m: m, bubbles: true).id(turn.id) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
            }
            // The conversation slips under the header instead of being cut by a line.
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.025), .init(color: .black, location: 1)], startPoint: .top, endPoint: .bottom))
            .onChange(of: m.turns.last?.reply) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: m.turns.count) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: m.turns.last?.cards.count) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: m.turns.last?.confirm) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }
}

/// The caption beside the orb: a live wave and your words while you talk; when you stop, a tick and the exact words
/// Shua is acting on. It never takes a click.
struct OrbCaption: View {
    @ObservedObject var m: NotchModel
    @ObservedObject var home: OrbHome

    private enum Mode: Equatable { case listening, heard, working, saying, done }
    private var mode: Mode {
        if m.activity == .listening && !home.captionFinal { return .listening }
        if home.captionFinal { return .heard }
        if home.working != nil { return m.activity == .speaking ? .saying : .working }
        return .done
    }

    var body: some View {
        let mode = mode
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                switch mode {
                case .listening:
                    VoiceWaveView(tint: Color(red: 0.45, green: 0.7, blue: 1), active: true).transition(.opacity)
                case .working, .saying:
                    WorkSpinner(fast: mode == .working).frame(width: 22, height: 22).transition(.scale.combined(with: .opacity))
                case .heard, .done:
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.accent)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: mode == .listening ? 58 : 24, height: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(label(mode)).font(Theme.font(11, .semibold)).foregroundStyle(.white.opacity(0.45))
                    .contentTransition(.interpolate)
                // Solid white words that ease from one reading to the next (no per-word fading, which flickered), the
                // newest always in view: only the last 150 characters show.
                Text(words(mode))
                    .font(Theme.font(15, .medium))
                    .foregroundStyle(.white.opacity(mode == .listening && home.caption.isEmpty ? 0.45 : 1))
                    .lineLimit(3).truncationMode(.head).fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.interpolate)
                    .animation(.easeOut(duration: 0.18), value: words(mode))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(red: 0.06, green: 0.065, blue: 0.085).opacity(0.95)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .padding(10)
        .animation(Theme.spring, value: mode)
        .frame(width: OrbHome.captionSize.width, height: OrbHome.captionSize.height)
    }

    private func label(_ mode: Mode) -> String {
        switch mode {
        case .listening: return "Listening"
        case .heard: return "Heard"
        case .working: return home.workStep > 1 ? "Working, step \(home.workStep)" : "Working"
        case .saying: return "Saying"
        case .done: return "Done"
        }
    }

    private func words(_ mode: Mode) -> String {
        switch mode {
        case .listening: return home.caption.isEmpty ? "Go ahead, I'm listening…" : String(home.caption.suffix(150))
        case .heard: return String(home.caption.suffix(150))
        case .working: return (home.working ?? "Thinking") + "…"
        case .saying: return String((home.working ?? "").suffix(150))
        case .done: return m.turns.last.map { $0.reply.isEmpty ? "All set" : String($0.reply.prefix(150)) } ?? "All set"
        }
    }
}

/// A small comet circling, timed by the clock so it never stops partway.
struct WorkSpinner: View {
    var fast = true
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let period = fast ? 0.9 : 1.6
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 2.2)
                Circle().trim(from: 0, to: 0.3)
                    .stroke(AngularGradient(colors: [Theme.accent.opacity(0), Theme.accent], center: .center,
                                            startAngle: .degrees(0), endAngle: .degrees(108)),
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.radians(t.truncatingRemainder(dividingBy: period) / period * 2 * .pi))
            }
        }
    }
}
