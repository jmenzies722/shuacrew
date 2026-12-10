import AppKit
import SwiftUI

/// Screen grab to Shua: draw a box anywhere on screen (⌃⌥G), the piece you picked flies up into the notch, and Shua
/// offers to explain it, translate it, copy its text or act on it. The crop is saved in ~/.shuacrew/grabs (0600,
/// pruned after a day) and goes with the question as a dropped file would.
@MainActor
enum ScreenGrab {
    static let folder = NSHomeDirectory() + "/.shuacrew/grabs"
    private static let selector = RegionSelector()

    /// Select an area; `done` gets the saved crop, or nil if you pressed Esc. `notch` is where it flies to.
    static func start(excluding: [Int], notch: @escaping () -> NSPoint, done: @escaping (URL?) -> Void) {
        let previous = NSWorkspace.shared.frontmostApplication
        selector.start(excluding: excluding) { result in
            // Give the keyboard back to the app you were in (the selection overlay took it).
            previous?.activate()
            guard let b64 = result["data"] as? String, let data = Data(base64Encoded: b64), let image = NSImage(data: data) else {
                if let error = result["error"] as? String { Log.line("grab: \(error)") }
                done(nil); return
            }
            prune()
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let url = URL(fileURLWithPath: folder + "/Grab \(f.string(from: Date())).jpg")
            FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
            if let r = rect(result) { fly(image, from: r, to: notch()) { done(url) } } else { done(url) }
        }
    }

    private static func rect(_ r: [String: Any]) -> NSRect? {
        guard let x = r["x"] as? Double, let y = r["y"] as? Double, let w = r["w"] as? Double, let h = r["h"] as? Double else { return nil }
        return NSRect(x: x, y: y, width: w, height: h)
    }

    /// The crop animation: the piece you picked lifts off the screen, shrinks and rounds as it flies into the notch.
    private static func fly(_ image: NSImage, from rect: NSRect, to target: NSPoint, done: @escaping () -> Void) {
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 4)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true; panel.ignoresMouseEvents = true
        panel.sharingType = .none
        let view = NSImageView(frame: NSRect(origin: .zero, size: rect.size))
        view.image = image; view.imageScaling = .scaleAxesIndependently
        view.wantsLayer = true
        view.layer?.cornerRadius = 6; view.layer?.masksToBounds = true
        view.layer?.borderColor = NSColor(Theme.accent).cgColor; view.layer?.borderWidth = 2
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        panel.orderFrontRegardless()
        Sounds.play(.heard)
        let side: CGFloat = 34
        let end = NSRect(x: target.x - side / 2, y: target.y - side / 2, width: side, height: side * min(1.4, max(0.6, rect.height / max(rect.width, 1))))
        // A small lift first (it comes off the page), then the flight.
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().setFrame(rect.insetBy(dx: -6, dy: -6), display: true)
        }, completionHandler: {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.42
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.75, 0.2)
                panel.animator().setFrame(end, display: true)
                panel.animator().alphaValue = 0.15
                view.layer?.cornerRadius = 10
            }, completionHandler: {
                panel.orderOut(nil)
                done()
            })
        })
    }

    /// Grabs older than a day go.
    private static func prune() {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] {
            let path = folder + "/" + name
            if let d = (try? fm.attributesOfItem(atPath: path))?[.creationDate] as? Date, Date().timeIntervalSince(d) > 86_400 { try? fm.removeItem(atPath: path) }
        }
    }
}

/// What to do with a grab: one tap each.
struct GrabChips: View {
    @ObservedObject var m: NotchModel
    private let options: [(String, String, String)] = [
        ("text.magnifyingglass", "Explain", "Explain what's in this screenshot, simply. If it's an error, say the cause and the fix."),
        ("character.bubble", "Translate", "Translate the text in this screenshot into English (or, if it's already English, into the language I most likely want). Show the translation as a note card."),
        ("doc.on.doc", "Copy text", "Copy all the text in this screenshot to my clipboard, exactly, and say how many words it was."),
        ("ticket", "File a ticket", "Write a ticket from this screenshot: a clear title, what happened, what was expected and the steps, with the exact text from the picture. Show it to me first; create it in Linear only after I say yes."),
        ("bolt.fill", "Do it", "Act on what's in this screenshot: if it's an error, fix it; if it's a task, a form or a link, do it for me. Ask before anything that sends, buys or deletes."),
    ]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                Chip(symbol: o.0, text: o.1, glow: i == 0) { m.submit(o.2) }
            }
            Spacer(minLength: 0)
        }
    }
}
