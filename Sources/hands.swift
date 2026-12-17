// Hands: lets Claude see and drive the physical screen through the `clarvis` CLI.
//   clarvis screen                    → screenshot (points-sized PNG, Clarvis's own overlays hidden)
//   clarvis click X Y [right|double]  → click at screenshot coordinates
//   clarvis move X Y
//   clarvis type "text"               → types text into the focused field
//   clarvis key cmd+l | return | tab | esc | up …
//   clarvis scroll down|up|left|right [N]
// Coordinates are the latest screenshot's pixels = screen points, origin top-left of the main display.
import AppKit
import ApplicationServices
import Carbon
import ScreenCaptureKit

let screensDir = dataDir + "/screens"

func handsReady(prompt: Bool) -> (ax: Bool, screen: Bool) {
    let ax = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary)
    let screen = CGPreflightScreenCaptureAccess() || (prompt && CGRequestScreenCaptureAccess())
    return (ax, screen)
}

private func capture(to path: String) throws -> (Int, Int) {
    let sem = DispatchSemaphore(value: 0)
    var result: Result<(Int, Int), Error> = .failure(NSError(domain: "clarvis", code: 1))
    Task.detached {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first
            else { throw NSError(domain: "clarvis", code: 2, userInfo: [NSLocalizedDescriptionKey: "no display"]) }
            let mine = content.applications.filter { $0.bundleIdentifier == appID }
            let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.width = display.width      // points, so screenshot pixels == click coordinates
            cfg.height = display.height
            cfg.showsCursor = true
            let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            let url = URL(fileURLWithPath: path) as CFURL
            guard let dest = CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil) else {
                throw NSError(domain: "clarvis", code: 3, userInfo: [NSLocalizedDescriptionKey: "can't write png"])
            }
            CGImageDestinationAddImage(dest, img, nil)
            CGImageDestinationFinalize(dest)
            result = .success((display.width, display.height))
        } catch { result = .failure(error) }
        sem.signal()
    }
    sem.wait()
    return try result.get()
}

private func post(_ e: CGEvent?) { e?.post(tap: .cghidEventTap); usleep(12_000) }

private func mouse(_ type: CGEventType, _ p: CGPoint, _ button: CGMouseButton = .left, clicks: Int64 = 1) {
    let e = CGEvent(mouseEventSource: hidSource, mouseType: type, mouseCursorPosition: p, mouseButton: button)
    e?.setIntegerValueField(.mouseEventClickState, value: clicks)
    post(e)
}

private let keyCodes: [String: CGKeyCode] = [
    "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "esc": 53, "escape": 53,
    "left": 123, "right": 124, "down": 125, "up": 126, "forwarddelete": 117, "home": 115, "end": 119,
    "pageup": 116, "pagedown": 121,
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
    "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
    "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
    "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
]

/// Real hardware-level keyboard events (apps that track held keys, like games, see them).
private let hidSource = CGEventSource(stateID: .hidSystemState)
private let modifierKeys: [(CGEventFlags, CGKeyCode)] = [(.maskCommand, 55), (.maskShift, 56), (.maskAlternate, 58), (.maskControl, 59)]
private let extraKeys: [String: CGKeyCode] = [
    "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
    "f11": 103, "f12": 111, "capslock": 57, "shift": 56, "cmd": 55, "option": 58, "alt": 58, "ctrl": 59, "control": 59]

private func keyEvent(_ code: CGKeyCode, down: Bool, flags: CGEventFlags, modifier: Bool = false) {
    guard let e = CGEvent(keyboardEventSource: hidSource, virtualKey: code, keyDown: down) else { return }
    if modifier { e.type = .flagsChanged }
    e.flags = flags
    e.post(tap: .cghidEventTap)
}

/// Presses the modifiers down, taps (or holds) the key, then lets the modifiers go — like a person does.
private func tap(_ code: CGKeyCode, _ flags: CGEventFlags, hold: Double = 0.03) {
    var cur = CGEventFlags()
    for (f, k) in modifierKeys where flags.contains(f) {
        cur.insert(f); keyEvent(k, down: true, flags: cur, modifier: true); usleep(10_000)
    }
    keyEvent(code, down: true, flags: cur)
    usleep(useconds_t(max(0.01, hold) * 1_000_000))
    keyEvent(code, down: false, flags: cur)
    for (f, k) in modifierKeys.reversed() where flags.contains(f) {
        cur.remove(f); keyEvent(k, down: false, flags: cur, modifier: true); usleep(10_000)
    }
}

/// Which physical key (and Shift?) makes each character on the current keyboard layout.
private let layoutKeys: [Character: (CGKeyCode, Bool)] = {
    var map: [Character: (CGKeyCode, Bool)] = ["\n": (36, false), "\r": (36, false), "\t": (48, false), " ": (49, false)]
    guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
          let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return map }
    let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
    data.withUnsafeBytes { raw in
        guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
        for shift in [false, true] {
            for code in 0..<128 where !(65...92).contains(code) {   // skip the keypad
                var dead: UInt32 = 0, len = 0
                var chars = [UniChar](repeating: 0, count: 4)
                let mods: UInt32 = shift ? UInt32((shiftKey >> 8) & 0xFF) : 0
                UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), mods, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
                if len == 1, let ch = String(utf16CodeUnits: chars, count: 1).first, map[ch] == nil {
                    map[ch] = (CGKeyCode(code), shift)
                }
            }
        }
    }
    return map
}()

private func pressKey(_ combo: String, hold: Double = 0.03) -> Bool {
    var flags = CGEventFlags()
    var key: CGKeyCode?
    let parts = combo.lowercased().split(separator: "+").map(String.init)
    let mods: [String: CGEventFlags] = ["cmd": .maskCommand, "command": .maskCommand, "shift": .maskShift, "opt": .maskAlternate,
                                        "option": .maskAlternate, "alt": .maskAlternate, "ctrl": .maskControl, "control": .maskControl]
    for (i, part) in parts.enumerated() {
        if i < parts.count - 1, let f = mods[part] { flags.insert(f); continue }   // modifiers come before the key
        key = keyCodes[part] ?? extraKeys[part] ?? (part.count == 1 ? part.first.flatMap { layoutKeys[$0]?.0 } : nil)
    }
    guard let k = key else { return false }
    tap(k, flags, hold: hold)
    return true
}

/// Types text as real key presses (Shift for capitals/symbols). Only characters with no key on the
/// keyboard (emoji, accents) fall back to injected text.
private func typeText(_ text: String) {
    for ch in text {
        if let (code, shift) = layoutKeys[ch] {
            tap(code, shift ? .maskShift : [], hold: 0.018)
        } else {
            let units = Array(String(ch).utf16)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: hidSource, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                e?.post(tap: .cghidEventTap)
            }
        }
        usleep(14_000)
    }
}

// MARK: - FPS mouse: relative movement (what pointer-locked games read) and held buttons

private func cursor() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

/// Turns the view by (dx, dy) mouse counts, spread over `ms` like a real hand movement.
/// Sets the raw delta fields that first-person games read; the pointer also moves outside games.
private func look(_ dx: Double, _ dy: Double, ms: Double) {
    let steps = max(1, Int(ms / 8))
    var sentX = 0.0, sentY = 0.0
    let bounds = CGDisplayBounds(CGMainDisplayID())
    let left = CGEventSource.buttonState(.hidSystemState, button: .left)
    let right = CGEventSource.buttonState(.hidSystemState, button: .right)
    for i in 1...steps {
        // ease in/out so it doesn't snap
        let t = Double(i) / Double(steps), k = t * t * (3 - 2 * t)
        let stepX = (dx * k - sentX).rounded(), stepY = (dy * k - sentY).rounded()
        sentX += stepX; sentY += stepY
        var p = cursor()
        p.x = min(max(p.x + stepX, bounds.minX), bounds.maxX - 1)
        p.y = min(max(p.y + stepY, bounds.minY), bounds.maxY - 1)
        let type: CGEventType = left ? .leftMouseDragged : right ? .rightMouseDragged : .mouseMoved
        guard let e = CGEvent(mouseEventSource: hidSource, mouseType: type, mouseCursorPosition: p,
                              mouseButton: right && !left ? .right : .left) else { continue }
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(stepX))
        e.setIntegerValueField(.mouseEventDeltaY, value: Int64(stepY))
        e.post(tap: .cghidEventTap)
        usleep(8_000)
    }
}

private func button(_ right: Bool, down: Bool) {
    let p = cursor()
    let type: CGEventType = right ? (down ? .rightMouseDown : .rightMouseUp) : (down ? .leftMouseDown : .leftMouseUp)
    CGEvent(mouseEventSource: hidSource, mouseType: type, mouseCursorPosition: p, mouseButton: right ? .right : .left)?
        .post(tap: .cghidEventTap)
}

/// Handles a hands subcommand. Returns false if `argv[0]` isn't one.
func handsCommand(_ argv: [String]) -> Bool {
    guard let cmd = argv.first, ["screen", "screenshot", "click", "move", "type", "key", "scroll", "look", "fire", "mouse", "where"].contains(cmd) else { return false }
    let ready = handsReady(prompt: false)
    func num(_ i: Int) -> CGFloat? { argv.count > i ? Double(argv[i]).map { CGFloat($0) } : nil }

    switch cmd {
    case "screen", "screenshot":
        guard ready.screen else { print("ERROR: Clarvis needs Screen Recording permission (System Settings → Privacy & Security → Screen Recording). Tell the user."); exit(2) }
        try? FileManager.default.createDirectory(atPath: screensDir, withIntermediateDirectories: true)
        let path = screensDir + "/latest.png"
        do {
            let (w, h) = try capture(to: path)
            print("\(path)  (\(w)x\(h); click with these pixel coordinates). Read the file to see the screen.")
        } catch { print("ERROR: screenshot failed: \(error.localizedDescription)"); exit(1) }
    default:
        guard ready.ax else { print("ERROR: Clarvis needs Accessibility permission (System Settings → Privacy & Security → Accessibility). Tell the user."); exit(2) }
        switch cmd {
        case "click", "move":
            guard let x = num(1), let y = num(2) else { print("usage: clarvis \(cmd) X Y [right|double]"); exit(1) }
            let p = CGPoint(x: x, y: y)
            mouse(.mouseMoved, p)
            if cmd == "click" {
                let mode = argv.count > 3 ? argv[3] : ""
                if mode == "right" {
                    mouse(.rightMouseDown, p, .right); mouse(.rightMouseUp, p, .right)
                } else {
                    mouse(.leftMouseDown, p); mouse(.leftMouseUp, p)
                    if mode == "double" { mouse(.leftMouseDown, p, clicks: 2); mouse(.leftMouseUp, p, clicks: 2) }
                }
            }
            print("ok: \(cmd) \(Int(x)),\(Int(y))")
        case "type":
            let text = argv.dropFirst().joined(separator: " ")
            typeText(text)
            print("ok: typed \(text.count) characters")
        case "key":
            let hold = argv.firstIndex(of: "--hold").flatMap { $0 + 1 < argv.count ? Double(argv[$0 + 1]) : nil } ?? 0.03
            guard argv.count > 1, pressKey(argv[1], hold: hold) else { print("usage: clarvis key cmd+l | return | w --hold 2 | …"); exit(1) }
            print("ok: key \(argv[1])\(hold > 0.05 ? " held \(hold)s" : "")")
        case "look":
            // clarvis look DX DY [--ms 150]   (positive DX = turn right, positive DY = look down)
            guard let dx = num(1), let dy = num(2) else { print("usage: clarvis look DX DY [--ms 150]"); exit(1) }
            let ms = argv.firstIndex(of: "--ms").flatMap { $0 + 1 < argv.count ? Double(argv[$0 + 1]) : nil } ?? 150
            look(Double(dx), Double(dy), ms: ms)
            print("ok: look \(Int(dx)),\(Int(dy)) over \(Int(ms))ms")
        case "fire":
            // clarvis fire [seconds] [right]  — click (or hold) wherever the pointer is
            let secs = argv.count > 1 ? Double(argv[1]) ?? 0.05 : 0.05
            let right = argv.contains("right")
            button(right, down: true); usleep(useconds_t(max(0.03, secs) * 1_000_000)); button(right, down: false)
            print("ok: fire \(secs)s")
        case "mouse":
            // clarvis mouse down|up [right]
            guard argv.count > 1, ["down", "up"].contains(argv[1]) else { print("usage: clarvis mouse down|up [right]"); exit(1) }
            button(argv.contains("right"), down: argv[1] == "down")
            print("ok: mouse \(argv[1])")
        case "where":
            let p = cursor(); print("\(Int(p.x)) \(Int(p.y))")
        case "scroll":
            let dir = argv.count > 1 ? argv[1] : "down"
            let n = Int32(argv.count > 2 ? Int(argv[2]) ?? 3 : 3)
            let (dy, dx): (Int32, Int32) = switch dir {
            case "up": (n * 3, 0)
            case "left": (0, n * 3)
            case "right": (0, -n * 3)
            default: (-n * 3, 0)
            }
            post(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0))
            print("ok: scrolled \(dir) \(n)")
        default: break
        }
    }
    return true
}
