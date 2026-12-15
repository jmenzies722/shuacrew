import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ShuaCrewCore

/// Spark's hands: mouse, keyboard, music, system and your Shortcuts.
/// Every action is checked here; the page only proposes. Mouse and keyboard need macOS Accessibility permission.
@MainActor
enum SparkHands {
    static func verifiedPress(_ element: AXUIElement, bundleId: String) -> AXError {
        guard trusted, ["com.apple.calculator", "dev.shuacrew.mac-task-fixture"].contains(bundleId), !offLimits.contains(bundleId) else { return .cannotComplete }
        return AXUIElementPerformAction(element, kAXPressAction as CFString)
    }
    /// Apps Spark never types into or clicks around in, whatever the model asks.
    static let offLimits: Set<String> = ["com.agilebits.onepassword7", "com.1password.1password", "com.bitwarden.desktop", "com.apple.keychainaccess", "com.lastpass.LastPass", "com.apple.Passwords"]

    static var trusted: Bool { AXIsProcessTrusted() }

    /// The app you're working in. Tapping the notch makes ShuaCrew the active app, so "the front app" would be
    /// ShuaCrew itself: keys typed into Spark's own panel, buttons searched for in ShuaCrew ("Typing isn't
    /// registering"). So Shua aims at the window you can actually see on top (ScreenTarget): another app's, or
    /// ShuaCrew's own main window — which has no `target` here (Shua uses its page controls for that).
    static var target: NSRunningApplication? {
        if case .app(let pid, _) = aim() { return NSRunningApplication(processIdentifier: pid) }
        return nil
    }
    /// Self-test only: resolve as if ShuaCrew were the active app (the notch took focus), without taking focus.
    static var assumeShuaCrewInFront = false
    /// Where Shua's eyes and hands are right now, from the real window stack (see ScreenTarget).
    static func aim() -> ScreenTarget {
        watchApps()
        let me = ProcessInfo.processInfo.processIdentifier
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.map { w -> ScreenTarget.Window in
            let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
            return ScreenTarget.Window(pid: Int32(w[kCGWindowOwnerPID as String] as? Int ?? 0), number: w[kCGWindowNumber as String] as? Int ?? 0,
                                       layer: w[kCGWindowLayer as String] as? Int ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0,
                                       alpha: w[kCGWindowAlpha as String] as? Double ?? 1, owner: w[kCGWindowOwnerName as String] as? String ?? "")
        }
        // ShuaCrew's real windows (its main window, Settings): titled, not panels. The notch and the buddy are panels.
        let appWindows = Set(NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) && $0.styleMask.contains(.titled) }.map(\.windowNumber))
        let front = assumeShuaCrewInFront ? me : NSWorkspace.shared.frontmostApplication?.processIdentifier
        return ScreenTarget.pick(frontPid: front, selfPid: me, selfAppWindows: appWindows, windows: windows,
                                 lastWorkPid: workApp.flatMap { $0.isTerminated ? nil : $0.processIdentifier })
    }
    private static var workApp: NSRunningApplication?, watching: NSObjectProtocol?
    static func watchApps() {
        guard watching == nil else { return }
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != Bundle.main.bundleIdentifier { workApp = front }
        watching = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
            MainActor.assumeIsolated { workApp = app }
        }
    }
    /// Keys go to the key window of the active app — so before typing, pressing keys or pressing by name, give the
    /// keyboard back to the app you're working in (if the notch took it) and wait until it really has it.
    static func focusTarget(_ then: @escaping @MainActor () -> Void) {
        guard let app = target, NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier else { then(); return }
        MacActions.bringToFront(app.bundleIdentifier, tries: 4)
        var waited = 0.0
        func check() {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier || waited >= 1.2 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { then() }; return }
            waited += 0.05; DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { check() }
        }
        check()
    }
    static func askForAccess() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

    // MARK: mouse & keyboard

    /// Screenshot fractions (from the top-left of `screen`) to the global event space (origin top-left of the main display).
    static func eventPoint(x: Double, y: Double, on screen: NSScreen) -> CGPoint {
        let f = screen.frame, mainHeight = NSScreen.screens.first?.frame.height ?? f.height
        let appKit = CGPoint(x: f.minX + x * f.width, y: f.maxY - y * f.height)
        return CGPoint(x: appKit.x, y: mainHeight - appKit.y)
    }

    static func act(_ a: [String: Any], screen: NSScreen) -> (ok: Bool, message: String) {
        guard trusted else { askForAccess(); return (false, "Shua needs Accessibility access: System Settings → Privacy & Security → Accessibility → turn on ShuaCrew, then ask again.") }
        if let front = target?.bundleIdentifier, offLimits.contains(front) {
            return (false, "Shua doesn't touch password managers.")
        }
        let num = { (k: String) -> Double? in (a[k] as? Double).flatMap { (0...1).contains($0) ? $0 : nil } }
        switch a["type"] as? String {
        case "click":
            guard let x = num("x"), let y = num("y") else { return (false, "No place to click.") }
            var p = eventPoint(x: x, y: y, on: screen), note = ""
            let right = a["button"] as? String == "right", count = (a["double"] as? Bool ?? false) ? 2 : 1
            // Check before clicking: what's under that spot NOW? The screen may have changed since Spark looked.
            if let label = (a["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                switch SparkPress.verify(label: label, at: p) {
                case .confirmed, .unknown: break                                   // it's there (or this app can't tell us): click
                case .moved(let now): p = now; note = " (it had moved, so I clicked where it is now)"
                case .gone(let there):
                    return (false, "Didn't click: “\(label)” isn't where it was\(there.map { " — that spot is now “\($0)”" } ?? ""). Take a fresh look before the next step.")
                }
            }
            click(at: p, right: right, count: count)
            return (true, "\(count == 2 ? "Double-clicked" : right ? "Right-clicked" : "Clicked") \((a["label"] as? String).map { "“\($0)”" } ?? "")\(note)")
        case "type":
            guard let text = a["text"] as? String, !text.isEmpty, text.count <= 2000 else { return (false, "Nothing to type.") }
            if focusedIsSecure() { return (false, "That's a password field. Shua won't type there.") }
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier != Bundle.main.bundleIdentifier else { return (false, "Couldn't give the keyboard back to \(target?.localizedName ?? "your app") — click into it, then ask again.") }
            if focusedPid() == ProcessInfo.processInfo.processIdentifier, target != nil { return (false, "Didn't type: the keyboard is still on Shua's own panel. Click into the field, then try again.") }
            let into = target?.localizedName ?? "the app"
            let before = focusedValue()
            // A line break is the Return key and a tab is Tab (typed as text, most fields ignore them or go wrong).
            for (i, part) in text.components(separatedBy: "\n").enumerated() {
                if i > 0 { press(CGKeyCode(kVK_Return), flags: []) }
                for (j, piece) in part.components(separatedBy: "\t").enumerated() {
                    if j > 0 { press(CGKeyCode(kVK_Tab), flags: []) }
                    if !piece.isEmpty { type(piece) }
                }
            }
            return confirmTyped(text, before: before, into: into)
        case "key":
            guard let combo = a["keys"] as? String, let (code, flags) = parseKeys(combo) else { return (false, "Unknown keys.") }
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier != Bundle.main.bundleIdentifier else { return (false, "Couldn't give the keyboard back to \(target?.localizedName ?? "your app") — click into it, then ask again.") }
            press(code, flags: flags)
            return (true, "Pressed \(combo) in \(target?.localizedName ?? "the app")")
        case "scroll":
            let p = num("x").flatMap { x in num("y").map { eventPoint(x: x, y: $0, on: screen) } }
            if let p { CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap) }
            let amount = max(-30, min(30, Int(a["amount"] as? Double ?? -5)))
            CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(amount), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
            return (true, "Scrolled \(amount < 0 ? "down" : "up")")
        case "hover":
            guard let x = num("x"), let y = num("y") else { return (false, "No place to hover.") }
            let p = eventPoint(x: x, y: y, on: screen)
            // Two moves a few pixels apart: many apps open a hover menu only on movement, not on a pointer that appears.
            move(to: CGPoint(x: p.x - 3, y: p.y - 3)); usleep(40_000); move(to: p)
            usleep(350_000) // long enough for a tooltip or hover menu to open before the next look
            return (true, "Hovered over \((a["label"] as? String).map { "“\($0)”" } ?? "the spot")")
        case "drag":
            guard let f = a["from"] as? [Double], let t = a["to"] as? [Double], f.count == 2, t.count == 2,
                  f.allSatisfy({ (0...1).contains($0) }), t.allSatisfy({ (0...1).contains($0) }) else { return (false, "No start or end to drag between.") }
            drag(from: eventPoint(x: f[0], y: f[1], on: screen), to: eventPoint(x: t[0], y: t[1], on: screen))
            return (true, "Dragged \((a["label"] as? String).map { "“\($0)”" } ?? "it")")
        default:
            return (false, "Shua can't do that.")
        }
    }

    /// Say what's really in the field now, so a step that didn't land is never reported as done. When the field can be
    /// read and plainly didn't change, try the other ways in: insert through Accessibility, then paste.
    private static func confirmTyped(_ text: String, before: String?, into: String) -> (ok: Bool, message: String) {
        func check(after micros: useconds_t) -> (TypeCheck, String) {
            usleep(micros)
            let now = focusedValue()
            return (TypeCheck.judge(before: before, after: now, text: text), now.map { $0.count > 80 ? "…" + $0.suffix(80) : $0 } ?? "")
        }
        var (result, shown) = check(after: 120_000)
        if result == .nothing { (result, shown) = check(after: 400_000) } // a slow app, not a miss: don't type it twice
        var how = "Typed"
        // Not with Return or Tab in it: those may have sent the text and emptied the field.
        if result == .nothing, !text.contains(where: { $0 == "\n" || $0 == "\t" }) {
            if insertAtCaret(text) { (result, shown) = check(after: 200_000); how = "Inserted" }
            if result == .nothing { Dictation.insert(text, exactly: true); (result, shown) = check(after: 400_000); how = "Pasted" }
        }
        switch result {
        case .landed: return (true, "\(how) \(text.count) characters into \(into) — the field now reads “\(shown)”")
        case .nothing: return (false, "Typing didn't land in \(into): the focused field still reads “\(shown)”. Click into the right field (by x/y), then try again.")
        case .unchanged: return (true, "Sent \(text.count) characters to \(into). The field already read “\(shown)” and didn't change, so check the screenshot.")
        case .unreadable: return (true, "NOT CONFIRMED: sent \(text.count) characters to \(into), but no readable text field has the keyboard, so they may have gone nowhere. Don't say it's done until a look shows the text; if it isn't there, click into the field (by x/y) first.")
        }
    }

    private static func focusedElement() -> AXUIElement? {
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &focused) == .success, let el = focused else { return nil }
        return (el as! AXUIElement)
    }

    private static func focusedPid() -> pid_t? {
        var pid: pid_t = 0
        guard let el = focusedElement(), AXUIElementGetPid(el, &pid) == .success else { return nil }
        return pid
    }

    private static func insertAtCaret(_ text: String) -> Bool {
        guard let el = focusedElement() else { return false }
        return AXUIElementSetAttributeValue(el, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }

    private static func move(to p: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    /// A drag the way a hand does it: press, a short hold so the app notices, a smooth path, a pause, then let go.
    /// Without the hold and the in-between moves, Finder, sliders and web drag-and-drop treat it as a click.
    static func drag(from a: CGPoint, to b: CGPoint) {
        move(to: a); usleep(60_000)
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: a, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(150_000)
        let steps = max(8, min(40, Int(hypot(b.x - a.x, b.y - a.y) / 12)))
        for i in 1...steps {
            let t = Double(i) / Double(steps), eased = t * t * (3 - 2 * t)
            let p = CGPoint(x: a.x + (b.x - a.x) * eased, y: a.y + (b.y - a.y) * eased)
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
            usleep(12_000)
        }
        usleep(120_000) // a drop target often highlights first; letting go at once can land before it is ready
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: b, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    static func click(at p: CGPoint, right: Bool, count: Int) {
        let (down, up, button): (CGEventType, CGEventType, CGMouseButton) = right ? (.rightMouseDown, .rightMouseUp, .right) : (.leftMouseDown, .leftMouseUp, .left)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: button)?.post(tap: .cghidEventTap)
        usleep(40_000)
        for n in 1...count {
            for type in [down, up] {
                let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button)
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                e?.post(tap: .cghidEventTap)
                usleep(18_000)
            }
        }
    }

    private static func type(_ text: String) {
        // Unicode events type any character, whatever the keyboard layout; small chunks so apps keep up.
        let units = Array(text.utf16)
        var i = 0
        while i < units.count {
            let chunk = Array(units[i..<min(i + 16, units.count)])
            for keyDown in [true, false] {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: keyDown)
                e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                e?.post(tap: .cghidEventTap)
            }
            usleep(12_000)
            i += 16
        }
    }

    private static func press(_ code: CGKeyCode, flags: CGEventFlags) {
        for keyDown in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: keyDown)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
            usleep(15_000)
        }
    }

    /// "cmd+shift+4", "return", "esc", "cmd+space", "down"…
    static func parseKeys(_ combo: String) -> (CGKeyCode, CGEventFlags)? {
        var flags: CGEventFlags = []
        var key: CGKeyCode?
        let named: [String: Int] = ["return": kVK_Return, "enter": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete, "backspace": kVK_Delete,
            "escape": kVK_Escape, "esc": kVK_Escape, "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
            "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown, "f5": kVK_F5,
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I,
            "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
            "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash, "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket]
        for part in combo.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "cmd", "command", "⌘": flags.insert(.maskCommand)
            case "shift", "⇧": flags.insert(.maskShift)
            case "opt", "option", "alt", "⌥": flags.insert(.maskAlternate)
            case "ctrl", "control", "⌃": flags.insert(.maskControl)
            default: guard let k = named[part], key == nil else { return nil }; key = CGKeyCode(k)
            }
        }
        // ⌘Q quits whatever is in front; Spark leaves that to you.
        if key == CGKeyCode(kVK_ANSI_Q) && flags.contains(.maskCommand) { return nil }
        return key.map { ($0, flags) }
    }

    /// Is keyboard focus in a password field? Then Spark never types.
    /// The text in whatever field has the keyboard (nil when the app doesn't say).
    private static func focusedValue() -> String? {
        var focused: CFTypeRef?, value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &focused) == .success, let el = focused,
              AXUIElementCopyAttributeValue(el as! AXUIElement, kAXValueAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func focusedIsSecure() -> Bool {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success, let element = focused else { return false }
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSubroleAttribute as CFString, &role)
        return (role as? String) == kAXSecureTextFieldSubrole
    }

    // MARK: music, system, Shortcuts

    /// Every Music/Spotify AppleScript runs here, one at a time and never on the main thread: an app that's slow to
    /// answer (Music once took 120 s) used to freeze the notch and the whole UI until it gave up. Each call is also
    /// capped at 2 s, and a player that stops answering is left alone for a minute.
    nonisolated static let musicQueue = DispatchQueue(label: "shuacrew.music", qos: .userInitiated)
    nonisolated(unsafe) private static var quietUntil: [String: Date] = [:]
    nonisolated private static func timed(_ app: String, _ body: String) -> String? {
        if let until = quietUntil[app], until > Date() { return nil }
        var error: NSDictionary?
        let result = NSAppleScript(source: "with timeout of 2 seconds\n\(body)\nend timeout")?.executeAndReturnError(&error)
        if let code = error?[NSAppleScript.errorNumber] as? Int, code == -1712 || code == -600 { quietUntil[app] = Date().addingTimeInterval(60) }
        return error == nil ? (result?.stringValue ?? "") : nil
    }

    /// Shuffle and repeat as the player has them now ("true,all"), or nil if it didn't answer.
    nonisolated static func playerModes(_ app: String) -> String? {
        timed(app, app == "Spotify" ? "tell application \"Spotify\" to return (shuffling as text) & \",\" & (repeating as text)"
                                    : "tell application \"Music\" to return (shuffle enabled as text) & \",\" & (song repeat as text)")
    }

    nonisolated static func media(_ a: [String: Any]) -> (ok: Bool, message: String) {
        let command = a["command"] as? String ?? "toggle"
        if command.hasPrefix("volume") {
            let step = command == "volume_up" ? 12 : command == "volume_down" ? -12 : 0
            let level = step == 0 ? max(0, min(100, Int(a["level"] as? Double ?? 50))) : nil
            return volume(level: level, delta: step)
        }
        if command == "mute" { return runResult("set volume with output muted") != nil ? (true, "Muted") : (false, "Couldn't mute.") }
        let asked = ["spotify": "Spotify", "music": "Music"][(a["app"] as? String ?? "").lowercased()]
        // Never claim Spotify when it isn't installed: say so if you asked for it by name, otherwise use Music.
        let hasSpotify = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client") != nil
        if asked == "Spotify" && !hasSpotify { return (false, "Spotify isn't installed on this Mac, so I can't use it. I can play it in Apple Music instead.") }
        let app = asked ?? runningPlayer() ?? "Music"
        // Apple Music (and Spotify where it allows): playlists, shuffle, repeat, favourite, add to library, seek.
        let safeQuery = ((a["query"] as? String) ?? "").replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "").trimmingCharacters(in: .whitespaces)
        switch command {
        case "playlist":
            guard !safeQuery.isEmpty else { return (false, "Which playlist?") }
            if app == "Spotify" {
                NSWorkspace.shared.open(URL(string: "spotify:search:\(safeQuery.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? safeQuery)")!)
                return (true, "Spotify doesn't let apps start playlists by name, so I searched for “\(safeQuery)”.")
            }
            let r = timed("Music", """
            tell application "Music"
              set hits to (every user playlist whose name contains "\(safeQuery)")
              if (count of hits) = 0 then return "none"
              play item 1 of hits
              return name of item 1 of hits
            end tell
            """)
            return r == nil ? (false, "Music didn't answer.") : r == "none" ? (false, "You don't have a playlist called “\(safeQuery)”.") : (true, "Playing your \(r!) playlist.")
        case "shuffle":
            let on = a["on"] as? Bool ?? true
            let ok = timed(app, app == "Spotify" ? "tell application \"Spotify\" to set shuffling to \(on)" : "tell application \"Music\" to set shuffle enabled to \(on)") != nil
            return ok ? (true, "Shuffle \(on ? "on" : "off").") : (false, "\(app) didn't answer.")
        case "repeat":
            let mode = ["off", "one", "all"].contains(a["mode"] as? String ?? "") ? a["mode"] as! String : "all"
            let ok = timed(app, app == "Spotify" ? "tell application \"Spotify\" to set repeating to \(mode != "off")" : "tell application \"Music\" to set song repeat to \(mode)") != nil
            return ok ? (true, mode == "off" ? "Repeat off." : mode == "one" ? (app == "Spotify" ? "Repeat on." : "Repeating this song.") : "Repeat on.") : (false, "\(app) didn't answer.")
        case "love":
            guard app == "Music" else { return (false, "Spotify doesn't let apps like songs; tap the heart in Spotify.") }
            let ok = timed("Music", "tell application \"Music\" to set favorited of current track to true") != nil || timed("Music", "tell application \"Music\" to set loved of current track to true") != nil
            return ok ? (true, "Added to your favourites.") : (false, "Couldn't favourite this song.")
        case "add_to_library":
            guard app == "Music" else { return (false, "Spotify doesn't let apps save songs; tap the plus in Spotify.") }
            let r = timed("Music", "tell application \"Music\" to duplicate current track to source \"Library\"")
            return r != nil ? (true, "Added to your library.") : (false, "Music wouldn't add this one from here; use ⋯ → Add to Library.")
        case "play_similar":
            // "Another song", "something like this": from YOUR library, chosen here, never a song the model remembers
            // (those usually aren't yours, and no app may start a catalog song). Same artist, then same genre, then
            // anything of yours; never the song already playing. by: "vibe" skips straight to the genre.
            guard app == "Music" else { return timed(app, "tell application \"\(app)\" to next track") != nil ? (true, "Skipped to the next song.") : (false, "\(app) didn't answer.") }
            let sameArtist = (a["by"] as? String) != "vibe"
            // A mood ("something chill") is a set of genres in your own library; no match falls through to the rest.
            let genres = SongMatch.moodGenres((a["mood"] as? String) ?? "").map { "genre contains \"\($0)\"" }.joined(separator: " or ")
            let r = timed("Music", """
            tell application "Music"
              set pool to {}
              set pid to ""
              \(genres.isEmpty ? "" : "set pool to (every track of library playlist 1 whose \(genres))")
              if (count of pool) = 0 then
                try
                  set cur to current track
                  set pid to persistent ID of cur
                  if \(sameArtist) then set pool to (every track of library playlist 1 whose artist is (artist of cur) and persistent ID is not pid)
                  if (count of pool) = 0 and (genre of cur) is not "" then set pool to (every track of library playlist 1 whose genre is (genre of cur) and persistent ID is not pid)
                end try
              end if
              if (count of pool) = 0 then
                if (count of tracks of library playlist 1) = 0 then return "none"
                set t to some track of library playlist 1
              else
                set t to some item of pool
              end if
              play t
              return (name of t) & " by " & (artist of t)
            end tell
            """)
            return r == nil ? (false, "Music didn't answer.") : r == "none" ? (false, "Your Music library is empty, so there's nothing of yours to play.") : (true, "Playing “\(r!)” from your library.")
        case "seek":
            let seconds = max(0, min(36_000, a["seconds"] as? Double ?? 0))
            return timed(app, "tell application \"\(app)\" to set player position to \(Int(seconds))") != nil ? (true, "Skipped to \(Int(seconds) / 60):\(String(format: "%02d", Int(seconds) % 60)).") : (false, "\(app) didn't answer.")
        default: break
        }
        // Open (not play) an artist, album or search: Spotify through its own search link; Music by handing the Apple
        // Music link straight to the Music app, so it opens there rather than in a browser.
        if command == "open_query", let q = (a["query"] as? String)?.trimmingCharacters(in: .whitespaces), !q.isEmpty {
            let term = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? q
            if app == "Spotify" || (a["app"] as? String)?.lowercased() == "spotify" {
                NSWorkspace.shared.open(URL(string: "spotify:search:\(term)")!)
                return (true, "Opening \(q) in Spotify.")
            }
            let link = URL(string: "https://music.apple.com/search?term=\(term)")!
            if let music = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") {
                NSWorkspace.shared.open([link], withApplicationAt: music, configuration: NSWorkspace.OpenConfiguration())
            } else { NSWorkspace.shared.open(link) }
            return (true, "Opening \(q) in Music.")
        }
        if command == "play_query", let q = (a["query"] as? String)?.trimmingCharacters(in: .whitespaces), !q.isEmpty {
            let safe = q.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "")
            if app == "Spotify" {
                let term = safe.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? safe
                NSWorkspace.shared.open(URL(string: "spotify:search:\(term)")!)
                return (true, "Searching Spotify for “\(safe)”")
            }
            // 1. Your library, if the ask is an artist, album or title as you'd type it ("Drake", "Views").
            let script = """
            tell application "Music"
              set hits to (every track of library playlist 1 whose name contains "\(safe)" or artist contains "\(safe)" or album contains "\(safe)" or genre contains "\(safe)")
              if (count of hits) > 0 then
                -- A title you named plays that song; an artist or album plays a different one of theirs each time.
                set exact to (every track of library playlist 1 whose name is "\(safe)")
                if (count of exact) > 0 then
                  set t to item 1 of exact
                else
                  set t to some item of hits
                  try
                    if (count of hits) > 1 and persistent ID of t is (persistent ID of current track) then set t to some item of hits
                  end try
                end if
                play t
                return (name of t) & " by " & (artist of t)
              end if
            end tell
            return "none"
            """
            if let r = timed("Music", script), r != "none" { return (true, "Playing “\(r)”.") }
            // 2. The exact song, from Apple's catalog: fixes misheard names ("Sleepy Hollow" → Sleepy Hallow) and splits
            //    "Ain't Nun by Sleepy Hallow" into title and artist, then plays it from your library if it's there.
            if let song = catalogSong(safe) {
                let title = SongMatch.coreTitle(song.title).replacingOccurrences(of: "\"", with: ""), artist = (song.artist.components(separatedBy: CharacterSet(charactersIn: "&,")).first ?? song.artist).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\"", with: "")
                let exact = """
                tell application "Music"
                  set hits to (every track of library playlist 1 whose name contains "\(title)" and artist contains "\(artist)")
                  if (count of hits) > 0 then
                    play item 1 of hits
                    return "ok"
                  end if
                end tell
                return "none"
                """
                if timed("Music", exact) == "ok" { return (true, "Playing “\(song.title)” by \(song.artist).") }
                // 3. Not in your library: Apple doesn't let any app start a catalog song, so open that exact song in Music.
                if let link = song.link, let url = URL(string: link.replacingOccurrences(of: "https://", with: "music://")),
                   let music = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") {
                    // Quietly, behind what you're doing: Music doesn't jump in front or take over the screen.
                    let quiet = NSWorkspace.OpenConfiguration(); quiet.activates = false
                    NSWorkspace.shared.open([url], withApplicationAt: music, configuration: quiet)
                    return (true, "“\(song.title)” by \(song.artist) isn't in your library, so it's waiting in Music, just press play there. Add it to your library and I'll play it straight away next time.")
                }
            }
            // Nothing by that name anywhere: say so, and don't pop a Music search window open on you every time.
            return (false, "I couldn't find “\(safe)” in your library or on Apple Music.")
        }
        let verb = ["play": "play", "pause": "pause", "toggle": "playpause", "next": "next track", "previous": "previous track"][command] ?? "playpause"
        return timed(app, "tell application \"\(app)\" to \(verb)") != nil ? (true, "\(app): \(command)") : (false, "\(app) didn't answer. If it asks, allow ShuaCrew in Privacy & Security → Automation.")
    }

    /// The song someone meant, from Apple's public catalog search (no account needed, 3 s at most).
    nonisolated static func catalogSong(_ query: String) -> (title: String, artist: String, link: String?)? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [URLQueryItem(name: "term", value: query), URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "limit", value: "10"),
                        URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US")]
        guard let url = c.url else { return nil }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var body: Data?
        URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 3)) { d, _, _ in body = d; done.signal() }.resume()
        guard done.wait(timeout: .now() + 3.5) == .success, let body,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let results = json["results"] as? [[String: Any]] else { return nil }
        let candidates = results.map { SongMatch.Candidate(title: $0["trackName"] as? String ?? "", artist: $0["artistName"] as? String ?? "") }
        guard let i = SongMatch.best(for: query, in: candidates) else { return nil }
        return (candidates[i].title, candidates[i].artist, results[i]["trackViewUrl"] as? String)
    }

    private static let nightShift: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY) != nil,
              let type = NSClassFromString("CBBlueLightClient") as? NSObject.Type else { return nil }
        let client = type.init()
        return client.responds(to: NSSelectorFromString("setEnabled:")) && client.responds(to: NSSelectorFromString("getBlueLightStatus:")) ? client : nil
    }()

    /// "Connect my AirPods" / "disconnect my headset": a paired device by name, through blueutil. Runs off the main
    /// thread (connecting can take seconds) and checks it really connected before saying so.
    nonisolated static func bluetoothDevice(_ a: [String: Any]) -> (ok: Bool, message: String) {
        guard let tool = ["/opt/homebrew/bin/blueutil", "/usr/local/bin/blueutil"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return (false, "Connecting devices needs blueutil: run “brew install blueutil” once.")
        }
        let run = { (args: [String], timeout: Double) -> String in
            let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.standardOutput = out; p.standardError = out
            guard (try? p.run()) != nil else { return "" }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
            p.waitUntilExit()
            return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let want = (a["device"] as? String ?? "").trimmingCharacters(in: .whitespaces), on = a["on"] as? Bool ?? true
        guard let data = run(["--paired", "--format", "json"], 5).data(using: .utf8),
              let paired = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], !paired.isEmpty else { return (false, "I couldn't read your paired Bluetooth devices.") }
        let names = paired.map { ($0["name"] as? String ?? "").replacingOccurrences(of: "\u{a0}", with: " ") }
        switch BluetoothMatch.pick(want, names: names) {
        case .none: return (false, "No paired device called “\(want)”. Paired: \(names.joined(separator: ", ")).")
        case .several(let i): return (false, "Which one: \(i.map { names[$0] }.joined(separator: " or "))?")
        case .one(let i):
            let name = names[i], address = paired[i]["address"] as? String ?? ""
            if on {
                if run(["--power"], 3) != "1" { _ = run(["--power", "1"], 5); usleep(1_200_000) }
                if run(["--is-connected", address], 3) == "1" { return (true, "\(name) \(name.lowercased().hasSuffix("pods") || name.lowercased().hasSuffix("buds") ? "are" : "is") already connected") }
                _ = run(["--connect", address], 15)
                for _ in 0..<8 { if run(["--is-connected", address], 3) == "1" { return (true, "Connected \(name)") }; usleep(500_000) }
                return (false, "\(name) didn't connect — make sure they're out of the case (or switched on) and nearby, then ask again.")
            }
            _ = run(["--disconnect", address], 10)
            return run(["--is-connected", address], 3) == "1" ? (false, "\(name) is still connected.") : (true, "Disconnected \(name)")
        }
    }

    static func system(_ a: [String: Any]) -> (ok: Bool, message: String) {
        switch a["what"] as? String {
        case "browser_js":
            guard let app = target, ShuaWeb.supports(app) else { return (false, "Open Chrome or Safari first, then ask again.") }
            return ShuaWeb.enableJavaScript(in: app)
        case "night_shift":
            // Night Shift has no public switch; this is the one Control Center itself uses (CoreBrightness).
            guard let client = nightShift else { return (false, "Night Shift can't be switched from here on this Mac. It's in System Settings → Displays → Night Shift.") }
            var status = [UInt8](repeating: 0, count: 64) // {active, enabled, …}: the second byte is "on"
            let get = unsafeBitCast(client.method(for: NSSelectorFromString("getBlueLightStatus:")), to: (@convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool).self)
            let was = get(client, NSSelectorFromString("getBlueLightStatus:"), &status) ? status[1] != 0 : nil
            let on = (a["on"] as? Bool) ?? !(was ?? false)
            let set = unsafeBitCast(client.method(for: NSSelectorFromString("setEnabled:")), to: (@convention(c) (AnyObject, Selector, Bool) -> Bool).self)
            guard set(client, NSSelectorFromString("setEnabled:"), on) else { return (false, "Night Shift didn't switch. It's in System Settings → Displays → Night Shift.") }
            return (true, was == on ? "Night Shift was already \(on ? "on" : "off")" : "Night Shift \(on ? "on" : "off")")
        case "dark_mode":
            let on = a["on"] as? Bool
            let script = on == nil ? "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode" : "tell application \"System Events\" to tell appearance preferences to set dark mode to \(on! ? "true" : "false")"
            return run(script) ? (true, "Dark mode \(on == nil ? "toggled" : on! ? "on" : "off")") : (false, "Couldn't change appearance. Allow ShuaCrew to control System Events in Privacy & Security → Automation.")
        case "sleep_display":
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["displaysleepnow"]
            return (try? p.run()) != nil ? (true, "Display sleeping") : (false, "Couldn't sleep the display.")
        case "volume", "volume_up", "volume_down":
            let what = a["what"] as? String
            let level = (a["level"] as? Int) ?? (a["level"] as? Double).map { Int($0) }
            // "volume" with no level is a question, not "set it to 50".
            if what == "volume", level == nil {
                let now = runResult("output volume of (get volume settings)") ?? "?"
                return (true, "The volume is \(now)%\(AudioOutputs.current().map { " on \($0.name)" } ?? "")")
            }
            return volume(level: what == "volume" ? max(0, min(100, level ?? 50)) : nil, delta: what == "volume_up" ? 12 : what == "volume_down" ? -12 : 0)
        case "mute":
            let on = a["on"] as? Bool ?? true
            return run("set volume output muted \(on)") ? (true, on ? "Muted" : "Unmuted") : (false, "Couldn't change mute.")
        case "lock":
            // The real lock (⌃⌘Q) when Spark may press keys; otherwise the display sleeps, which locks if your Mac asks for a password.
            if trusted, run("tell application \"System Events\" to keystroke \"q\" using {control down, command down}") { return (true, "Locked") }
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset"); p.arguments = ["displaysleepnow"]
            return (try? p.run()) != nil ? (true, "Screen off (it locks if your Mac asks for a password after sleep)") : (false, "Couldn't lock the screen.")
        case "screenshot":
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let path = NSHomeDirectory() + "/Desktop/Screenshot \(f.string(from: Date())).png"
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", path]
            guard (try? p.run()) != nil else { return (false, "Couldn't take a screenshot. Allow ShuaCrew in Privacy & Security → Screen Recording.") }
            p.waitUntilExit()
            return p.terminationStatus == 0 ? (true, "Screenshot saved to your Desktop") : (false, "Couldn't take a screenshot. Allow ShuaCrew in Privacy & Security → Screen Recording.")
        case "wifi":
            let on = a["on"] as? Bool ?? true
            let ports = Process(), pipe = Pipe(); ports.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup"); ports.arguments = ["-listallhardwareports"]; ports.standardOutput = pipe
            try? ports.run(); ports.waitUntilExit()
            let listing = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let device = listing.components(separatedBy: "Hardware Port: Wi-Fi").dropFirst().first?.components(separatedBy: "Device: ").dropFirst().first?.components(separatedBy: "\n").first ?? "en0"
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup"); p.arguments = ["-setairportpower", device, on ? "on" : "off"]
            guard (try? p.run()) != nil else { return (false, "Couldn't change Wi-Fi.") }
            p.waitUntilExit()
            return p.terminationStatus == 0 ? (true, "Wi-Fi \(on ? "on" : "off")") : (false, "Couldn't change Wi-Fi.")
        case "bluetooth":
            // macOS has no command for Bluetooth power; the small free `blueutil` does it (brew install blueutil).
            let on = a["on"] as? Bool ?? true
            guard let tool = ["/opt/homebrew/bin/blueutil", "/usr/local/bin/blueutil"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                // No blueutil: Shua does it itself, in a helper copy of the app (see main.swift) so a crash can't hurt.
                let h = Process(), out = Pipe(); h.executableURL = Bundle.main.executableURL; h.arguments = ["--bluetooth", on ? "1" : "0"]; h.standardOutput = out; h.standardError = FileHandle.nullDevice
                if (try? h.run()) != nil {
                    DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if h.isRunning { h.terminate() } } // never hang on a prompt (the page waits 8 s)
                    h.waitUntilExit()
                    let now = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    if h.terminationStatus == 0, now == (on ? "1" : "0") { return (true, "Bluetooth \(on ? "on" : "off")") }
                }
                return (false, "Bluetooth didn't switch from here on this Mac. Run “brew install blueutil” in Terminal once and I'll do it every time — or use Control Center.")
            }
            let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = ["--power", on ? "1" : "0"]
            guard (try? p.run()) != nil else { return (false, "Couldn't change Bluetooth.") }
            p.waitUntilExit()
            return p.terminationStatus == 0 ? (true, "Bluetooth \(on ? "on" : "off")") : (false, "Couldn't change Bluetooth.")
        case "empty_trash":
            return run("tell application \"Finder\" to empty the trash") ? (true, "Emptied the Trash") : (false, "Couldn't empty the Trash. Allow ShuaCrew to control Finder in Privacy & Security → Automation.")
        default:
            if let what = a["what"] as? String, let done = MacTools.run(what, a) { return done }
            return (false, "Shua can't change that.")
        }
    }

    /// Your Shortcuts: anything you've automated, Spark can run by name.
    static func shortcut(_ a: [String: Any]) async -> (ok: Bool, message: String) {
        guard let name = (a["name"] as? String)?.trimmingCharacters(in: .whitespaces), !name.isEmpty, name.count < 120 else { return (false, "Which Shortcut?") }
        return await withCheckedContinuation { done in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            p.arguments = ["run", name]
            p.terminationHandler = { proc in done.resume(returning: proc.terminationStatus == 0 ? (true, "Ran “\(name)”") : (false, "Couldn't run the Shortcut “\(name)”. Check the name in the Shortcuts app.")) }
            do { try p.run() } catch { done.resume(returning: (false, "Shortcuts isn't available.")) }
        }
    }

    nonisolated static func shortcutNames() -> [String] {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts"); p.arguments = ["list"]; p.standardOutput = out
        guard (try? p.run()) != nil else { return [] }
        p.waitUntilExit()
        return String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.split(separator: "\n").map(String.init).prefix(80).map { $0 } ?? []
    }

    /// While you and Spark talk, music steps aside: Music/Spotify dip to a quarter of their own volume (never paused),
    /// and go back to exactly the volume you had afterwards. Only players already playing; never launches one.
    nonisolated(unsafe) private static var ducked: [(app: String, volume: Int)] = []
    nonisolated static func duck(_ on: Bool) {
        let ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        if on {
            guard ducked.isEmpty else { return }
            for (app, id) in [("Music", "com.apple.Music"), ("Spotify", "com.spotify.client")] where ids.contains(id) {
                guard timed(app, "tell application \"\(app)\" to get player state as string") == "playing",
                      let volume = timed(app, "tell application \"\(app)\" to get sound volume").flatMap({ Int($0) }) else { continue }
                if timed(app, "tell application \"\(app)\" to set sound volume to \(max(5, volume / 4))") != nil { ducked.append((app, volume)) }
            }
        } else {
            for d in ducked where ids.contains(d.app == "Music" ? "com.apple.Music" : "com.spotify.client") { _ = timed(d.app, "tell application \"\(d.app)\" to set sound volume to \(d.volume)") }
            ducked = []
        }
    }

    /// What Music or Spotify is playing, for the notch: title, artist, state, position and artwork. Reads only a player
    /// that's already running (a `tell` would launch it), and fetches artwork once per track, shrunk to a small JPEG.
    /// For Spark to answer from: the song in detail, or your playlists.
    nonisolated static func musicInfo(_ op: String) -> (ok: Bool, message: String, output: String) {
        if op == "music_playlists" {
            // AppleScript lists don't come back as text: join the names inside the script.
            guard let names = timed("Music", """
            tell application "Music"
              set AppleScript's text item delimiters to " | "
              set found to (name of every user playlist whose smart is false and special kind is none)
              return found as text
            end tell
            """) else { return (false, "Music didn't answer.", "") }
            return (true, "Checked your playlists", names.isEmpty ? "You don't have any playlists of your own in Apple Music." : "Your Apple Music playlists: \(names)")
        }
        guard let app = runningPlayer() else { return (true, "Nothing's playing", "No music app is open.") }
        let detail = timed(app, app == "Music" ? """
            tell application "Music"
              if player state is stopped then return ""
              set t to current track
              set out to (name of t) & " — " & (artist of t) & " · album: " & (album of t) & " · genre: " & (genre of t)
              if (year of t) > 0 then set out to out & " · year: " & ((year of t) as string)
              return out & " · " & (player state as string)
            end tell
            """ : """
            tell application "Spotify"
              if player state is stopped then return ""
              return (name of current track) & " — " & (artist of current track) & " · album: " & (album of current track) & " · " & (player state as string)
            end tell
            """)
        guard let detail else { return (false, "\(app) didn't answer.", "") }
        guard !detail.isEmpty else { return (true, "Nothing's playing", "Nothing is playing in \(app).") }
        return (true, "Checked what's playing", "Now in \(app): \(detail)")
    }
    nonisolated(unsafe) private static var artCache: (id: String, url: String)?
    nonisolated static func nowPlaying() -> [String: Any]? {
        // Both players open: the one actually playing wins (Spotify used to win just for being open).
        let apps = runningPlayers()
        var paused: [String: Any]?
        for app in apps {
            guard let now = nowPlaying(in: app) else { continue }
            if now["playing"] as? Bool == true { return now }
            if paused == nil { paused = now }
        }
        return paused
    }
    nonisolated private static func nowPlaying(in app: String) -> [String: Any]? {
        let script = app == "Spotify" ? """
            tell application "Spotify"
              if player state is stopped then return "stopped"
              set t to current track
              return (player state as string) & tab & (name of t) & tab & (artist of t) & tab & (album of t) & tab & (player position as string) & tab & ((duration of t) / 1000 as string) & tab & (id of t) & tab & (artwork url of t)
            end tell
            """ : """
            tell application "Music"
              if player state is stopped then return "stopped"
              set t to current track
              return (player state as string) & tab & (name of t) & tab & (artist of t) & tab & (album of t) & tab & (player position as string) & tab & (duration of t as string) & tab & (persistent ID of t) & tab & ""
            end tell
            """
        guard let out = timed(app, script), out != "stopped" else { return nil }
        // The position is true as of now: the clock runs on from here, not from whenever the cover finishes loading.
        let readAt = Date().timeIntervalSinceReferenceDate
        let f = out.components(separatedBy: "\t")
        guard f.count >= 8, !f[1].isEmpty else { return nil }
        let number = { (s: String) in Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        if artCache?.id != f[6] { artCache = (f[6], app == "Spotify" ? f[7] : musicArtwork() ?? "") }
        return ["app": app, "playing": f[0] == "playing", "title": f[1], "artist": f[2], "album": f[3], "position": number(f[4]), "duration": number(f[5]), "art": artCache?.url ?? "", "readAt": readAt]
    }
    nonisolated private static func musicArtwork() -> String? {
        var error: NSDictionary?
        guard let data = NSAppleScript(source: "with timeout of 2 seconds\ntell application \"Music\" to get raw data of artwork 1 of current track\nend timeout")?.executeAndReturnError(&error).data, error == nil,
              let image = NSImage(data: data), let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        let side = 160, small = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        guard let small else { return nil }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: small)
        rep.draw(in: NSRect(x: 0, y: 0, width: side, height: side)); NSGraphicsContext.restoreGraphicsState()
        guard let jpeg = small.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
        return "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
    }

    /// The player commands go to: the only one open, or, with both open, the one that's playing.
    nonisolated private static func runningPlayer() -> String? {
        let apps = runningPlayers()
        guard apps.count > 1 else { return apps.first }
        return apps.first { timed($0, "tell application \"\($0)\" to return player state as string") == "playing" } ?? apps.first
    }
    /// Music first: it's the owner's player; Spotify is checked too when it's open.
    nonisolated private static func runningPlayers() -> [String] {
        let ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return [("com.apple.Music", "Music"), ("com.spotify.client", "Spotify")].filter { ids.contains($0.0) }.map(\.1)
    }
    /// Apple Music streams (not in your library) often have no artwork Music will hand over by script: the cover comes
    /// from Apple's public catalogue search instead (title and artist only, cached per song).
    nonisolated(unsafe) private static var catalogArt: [String: URL] = [:]
    static func catalogCover(title: String, artist: String) async -> URL? {
        let key = "\(title)\u{1}\(artist)"
        if let hit = catalogArt[key] { return hit }
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: "\(artist) \(title)"), .init(name: "entity", value: "song"), .init(name: "limit", value: "5")]
        guard let url = c.url, let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { return nil }
        let wanted = title.lowercased()
        let pick = results.first { ($0["trackName"] as? String)?.lowercased() == wanted } ?? results.first
        guard let small = pick?["artworkUrl100"] as? String,
              let big = URL(string: small.replacingOccurrences(of: "100x100bb", with: "600x600bb")) else { return nil }
        catalogArt[key] = big
        return big
    }
    /// Volume goes where the sound is: the HomePod/AirPlay speakers Music is playing to, or else this Mac's output
    /// (which already covers Bluetooth speakers and AirPods connected to it).
    nonisolated static func volume(level: Int?, delta: Int) -> (ok: Bool, message: String) {
        if let speakers = RemoteSpeakers.change(level: level, delta: delta) { return (true, "Volume: \(speakers)") }
        let script = level.map { "set volume output volume \($0)" } ?? "set volume output volume ((output volume of (get volume settings)) + (\(delta)))"
        guard run(script) else { return (false, "Couldn't change the volume.") }
        let now = runResult("output volume of (get volume settings)") ?? "?"
        return (true, "Volume \(now)%\(AudioOutputs.current().map { " on \($0.name)" } ?? "")")
    }

    @discardableResult nonisolated private static func run(_ source: String) -> Bool { runResult(source) != nil }
    nonisolated private static func runResult(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? (result?.stringValue ?? "") : nil
    }
}

// MARK: pressing things by name

/// Finds a control by what it's called in the frontmost app's accessibility tree ("Send", "Share", "New Tab") and presses it.
/// Far more reliable than coordinates: it keeps working when the window moves or the layout shifts.
@MainActor
enum SparkPress {
    struct Found { let element: AXUIElement; let center: CGPoint /* global, top-left origin */; let name: String }
    private static let pressable: Set<String> = [kAXButtonRole, kAXMenuItemRole, kAXMenuBarItemRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, "AXLink", "AXTab", kAXCellRole, kAXStaticTextRole, kAXImageRole, kAXDisclosureTriangleRole]

    static func find(_ label: String) -> Found? {
        lastOwner = nil
        let app = SparkHands.target
        if let app, !SparkHands.offLimits.contains(app.bundleIdentifier ?? ""), let hit = find(label, in: app) { return hit }
        // Not in the app you were using (or it isn't known yet): whatever else is on screen, top window first.
        for other in visibleApps() where other.processIdentifier != app?.processIdentifier {
            if let hit = find(label, in: other) { lastOwner = other; return hit }
        }
        return nil
    }
    /// Which app the last cross-app find landed in, so it can be brought forward before it's used.
    static var lastOwner: NSRunningApplication?
    /// Apps with ordinary windows on screen, front to back (at most four; password managers never).
    static func visibleApps() -> [NSRunningApplication] {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var pids: [pid_t] = []
        for w in info where (w[kCGWindowLayer as String] as? Int) == 0 {
            if let pid = w[kCGWindowOwnerPID as String] as? pid_t, !pids.contains(pid) { pids.append(pid) }
        }
        return pids.compactMap { NSRunningApplication(processIdentifier: $0) }
            // Not ShuaCrew itself: its own accessibility tree doesn't reach inside its page (ShuaWeb.actInMainWindow does).
            .filter { !SparkHands.offLimits.contains($0.bundleIdentifier ?? "") && $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }.prefix(4).map { $0 }
    }
    static func find(_ label: String, in app: NSRunningApplication) -> Found? {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        let want = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !want.isEmpty else { return nil }
        // The dialog or window you're looking at first — its Cancel is the Cancel you mean, and a big app's full tree
        // (System Settings) can use up the search before reaching a sheet.
        var front: [AXUIElement] = []
        for key in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var w: CFTypeRef?
            if AXUIElementCopyAttributeValue(root, key as CFString, &w) == .success, let w { front.append(w as! AXUIElement) }
        }
        var queue: [AXUIElement] = front + [root], seen = 0
        // ShuaCrew itself: only its ordinary main window — never Spark's notch, panels or cursor (its own Talk button).
        if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            var list: CFTypeRef?
            AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &list)
            queue = ((list as? [AXUIElement]) ?? []).filter { string($0, kAXSubroleAttribute) == kAXStandardWindowSubrole as String }
        }
        var partial: Found?
        while !queue.isEmpty, seen < 5000 {
            let el = queue.removeFirst(); seen += 1
            let role = string(el, kAXRoleAttribute) ?? ""
            if pressable.contains(role) {
                for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, "AXHelp"] {
                    guard let name = string(el, key)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name.count < 120 else { continue }
                    let n = name.lowercased()
                    if n == want, let c = center(el) { return Found(element: el, center: c, name: name) }
                    if partial == nil, n.contains(want) || (want.count > 3 && want.contains(n) && n.count > 2), let c = center(el) { partial = Found(element: el, center: c, name: name) }
                }
            }
            var children: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children) == .success, let list = children as? [AXUIElement] { queue.append(contentsOf: list) }
        }
        return partial
    }

    enum Check { case confirmed, moved(CGPoint), gone(String?), unknown }
    /// Does a control's name fit what Spark called it? (See LabelMatch, which is tested.)
    static func fits(_ name: String, _ label: String) -> Bool { LabelMatch.fits(name, label) }
    /// The names at a point in the front app: the element there and a few of its ancestors (a label inside a button, a row…).
    private static func names(at p: CGPoint, systemWide: Bool = false) -> [String] {
        let scope: AXUIElement
        if systemWide { scope = AXUIElementCreateSystemWide() }
        else { guard let app = SparkHands.target else { return [] }; scope = AXUIElementCreateApplication(app.processIdentifier) }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(scope, Float(p.x), Float(p.y), &hit) == .success, var el = hit else { return [] }
        var out: [String] = []
        for _ in 0..<4 {
            for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, "AXHelp"] { if let n = string(el, key)?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty, n.count < 120 { out.append(n) } }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &parent) == .success, let up = parent else { break }
            el = up as! AXUIElement
        }
        return out
    }
    /// Right before a click: is the thing Spark means still under the point? If it moved, where is it now? If it's gone
    /// (something else is there and it's nowhere to be found), don't click. Apps that describe nothing: can't tell.
    static func verify(label: String, at p: CGPoint) -> Check {
        let here = names(at: p)
        if here.contains(where: { fits($0, label) }) { return .confirmed }
        // Asking only the app you were using what's at that spot misses a window of another app sitting on top of it
        // (ShuaCrew's own main window over your terminal): ask the whole system what's really there.
        if names(at: p, systemWide: true).contains(where: { fits($0, label) }) { return .confirmed }
        if let found = locate(label, near: p) { return hypot(found.center.x - p.x, found.center.y - p.y) < 6 ? .confirmed : .moved(found.center) }
        return here.isEmpty ? .unknown : .gone(here.first)
    }
    /// The control that fits a label in the front app, nearest to where Spark aimed.
    static func locate(_ label: String, near p: CGPoint) -> Found? {
        guard let app = SparkHands.target, !SparkHands.offLimits.contains(app.bundleIdentifier ?? "") else { return nil }
        var queue: [AXUIElement] = [AXUIElementCreateApplication(app.processIdentifier)], seen = 0, best: (Found, CGFloat)?
        while !queue.isEmpty, seen < 5000 {
            let el = queue.removeFirst(); seen += 1
            if pressable.contains(string(el, kAXRoleAttribute) ?? "") {
                for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, "AXHelp"] {
                    guard let name = string(el, key)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name.count < 120, fits(name, label), let c = center(el) else { continue }
                    let d = hypot(c.x - p.x, c.y - p.y)
                    if best == nil || d < best!.1 { best = (Found(element: el, center: c, name: name), d) }
                    break
                }
            }
            var children: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &children) == .success, let list = children as? [AXUIElement] { queue.append(contentsOf: list) }
        }
        return best?.0
    }

    static let browsers: Set<String> = ["com.google.Chrome", "com.google.Chrome.beta", "com.apple.Safari", "company.thebrowser.Browser", "com.microsoft.edgemac", "org.mozilla.firefox", "com.brave.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera"]
    static func press(_ found: Found) -> Bool {
        // A web page answers a real click; an accessibility "press" on a link or tab can report success and do nothing
        // (GitHub's "Repositories 62", pressed twice, never opened). In browsers: click its exact centre.
        let web = browsers.contains(SparkHands.target?.bundleIdentifier ?? "")
        if !web, AXUIElementPerformAction(found.element, kAXPressAction as CFString) == .success { return true }
        // Some controls only answer to a real click.
        let p = found.center
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(30_000)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(18_000) }
        return true
    }

    private static func string(_ el: AXUIElement, _ key: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, key as CFString, &v) == .success else { return nil }
        return v as? String
    }
    private static func center(_ el: AXUIElement) -> CGPoint? {
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &size) == .success else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pos as! AXValue, .cgPoint, &p); AXValueGetValue(size as! AXValue, .cgSize, &s)
        guard s.width > 0, s.height > 0 else { return nil }
        return CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2)
    }
}

// MARK: running a command

/// A terminal command Spark runs for you, after ShuaCrew's policy has allowed it (and you have, when it asks).
/// Runs in your login shell from your home folder, 60 seconds at most; the output comes back so Spark can read it to you.
enum SparkShell {
    static func run(_ command: String, completion: @escaping @Sendable (Int32, String) -> Void) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", command]
        p.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        p.standardOutput = out; p.standardError = out
        let reader = out.fileHandleForReading
        let collected = LockedData()
        reader.readabilityHandler = { h in collected.append(h.availableData) }
        let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        p.terminationHandler = { proc in
            timer.cancel()
            reader.readabilityHandler = nil
            collected.append(reader.readDataToEndOfFile())
            let text = String(decoding: collected.data.prefix(64_000), as: UTF8.self)
            completion(proc.terminationStatus, text)
        }
        do { try p.run(); DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: timer) }
        catch { completion(-1, "Couldn't start the shell: \(error.localizedDescription)") }
    }
}

final class LockedData: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    func append(_ d: Data) { lock.lock(); buffer.append(d); lock.unlock() }
    var data: Data { lock.lock(); defer { lock.unlock() }; return buffer }
}
