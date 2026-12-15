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
    private var bag = Set<AnyCancellable>()
    private var snapshotRun: Bool { ProcessInfo.processInfo.environment["SHUACREW_NOTCH_SNAPSHOT"] != nil }

    func start(_ model: NotchModel) {
        self.model = model
        guard Self.enabled else { return }
        let p = orbPanel ?? makeOrbPanel(model)
        p.setFrameOrigin(savedOrigin(for: p.frame.size))
        onRight = p.frame.midX > (p.screen ?? NSScreen.main)?.frame.midX ?? 0
        p.orderFrontRegardless()
    }

    func stop() {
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
    func driving(_ on: Bool) {
        orbPanel?.ignoresMouseEvents = on
        if on {
            chatWasOpen = chatOpen
            if chatOpen, let c = chatPanel { c.orderOut(nil); chatOpen = false }
        } else if chatWasOpen {
            chatWasOpen = false
            showChat(focus: false)
        }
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
    var windowNumbers: (orb: CGWindowID?, chat: CGWindowID?) {
        (orbPanel.map { CGWindowID($0.windowNumber) }, chatPanel.map { CGWindowID($0.windowNumber) })
    }
}

/// A floating panel that can take the keyboard (for the field) without making ShuaCrew the active app.
final class ChatPanel: NSPanel {
    static let size = CGSize(width: 400, height: 540)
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

/// The chat beside the orb: a header with Shua and three quiet buttons, the conversation, and one bar to type or talk.
struct OrbChat: View {
    @ObservedObject var m: NotchModel
    @ObservedObject var home: OrbHome

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Color.white.opacity(0.06))
            if m.showClips {
                ClipboardPanel(m: m).padding(14)
            } else if m.turns.isEmpty {
                empty
            } else {
                talk
            }
            if !m.attachments.isEmpty {
                Attachments(m: m).frame(height: 24).padding(.horizontal, 14)
            }
            InputBar(m: m).padding(12)
        }
        .frame(width: ChatPanel.size.width, height: ChatPanel.size.height)
        .background { chrome }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    @ViewBuilder private var chrome: some View {
        if #available(macOS 26, *), GlassSurface<Capsule>.liquid {
            ZStack {
                Color.black.opacity(0.35)
                Color.clear.glassEffect(.regular.tint(Color(red: 0.06, green: 0.065, blue: 0.09).opacity(0.55)), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
        } else {
            RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color(red: 0.07, green: 0.075, blue: 0.095).opacity(0.96))
                .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ShuaFace(activity: m.activity, level: m.level, size: 20, mood: m.mood, lookX: m.lookX)
            VStack(alignment: .leading, spacing: 1) {
                Text("Shua").font(Theme.font(14, .semibold)).foregroundStyle(.white)
                Text(status).font(Theme.font(11.5, .medium)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 8)
            if m.activity != .idle && m.activity != .listening {
                IconButton(symbol: "stop.fill", help: "Stop (or press Esc twice)", tint: .red) { m.stop() }
                    .transition(.scale.combined(with: .opacity))
            }
            IconButton(symbol: m.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", help: m.muted ? "Turn Shua's voice on" : "Mute Shua's voice", tint: m.muted ? Theme.dim : Theme.accent) {
                withAnimation(Theme.spring) { m.muted.toggle() }
            }
            MoreMenu(m: m)
            IconButton(symbol: "xmark", help: "Close (Esc)") { home.hideChat() }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .animation(Theme.spring, value: m.activity == .idle)
    }

    private var status: String {
        switch m.activity {
        case .idle: return Guide.on ? "Guide mode: I point, you click" : "Here when you need me"
        case .listening: return m.heard.isEmpty ? "Listening…" : "Listening"
        case .speaking: return "Talking · talk over me to cut in"
        default: return m.statusLine
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Spacer()
            ShuaFace(activity: m.activity, level: m.level, size: 34, mood: m.mood, lookX: 0)
            Text("What can I do for you?").font(Theme.font(17, .semibold)).foregroundStyle(.white)
            Text("Type below, or hold ⌃⌥ and talk.\nI can use your apps, look at your screen,\nand walk you through things.")
                .font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.5)).multilineTextAlignment(.center).lineSpacing(2)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var talk: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(m.turns) { turn in TurnView(turn: turn, m: m).id(turn.id) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
            }
            .onChange(of: m.turns.last?.reply) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: m.turns.count) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: m.turns.last?.cards.count) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: m.turns.last?.confirm) { _, _ in withAnimation(Theme.spring) { proxy.scrollTo("end", anchor: .bottom) } }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }
}
