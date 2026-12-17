// Alternate caption styles, picked in Settings (config captionStyle):
//   classic: big centered text (Caption in caption.swift)
//   chat:    Snapchat-like stack on the left, "ME" / "CLAUDE" labels, no background
//   mini:    teeny recolorable text you can drag anywhere (position + color saved)
import AppKit

protocol CaptionStyle: AnyObject {
    func listening(_ heard: String, prompt: String?)
    func thinking(_ heard: String, tag: String)
    func say(_ text: String, hold: Bool)
    func stream(_ text: String)
    func streamDone(_ text: String, hold: Bool)
    func hide()
    func close()
}

let namedColors: [String: NSColor] = [
    "white": .white, "orange": accent, "blue": NSColor(red: 0.35, green: 0.67, blue: 1, alpha: 1),
    "green": NSColor(red: 0.3, green: 0.85, blue: 0.45, alpha: 1), "red": NSColor(red: 1, green: 0.27, blue: 0.33, alpha: 1),
    "pink": NSColor(red: 1, green: 0.45, blue: 0.75, alpha: 1), "purple": NSColor(red: 0.7, green: 0.5, blue: 1, alpha: 1),
    "yellow": NSColor(red: 1, green: 0.85, blue: 0.25, alpha: 1), "gray": NSColor(white: 0.7, alpha: 1),
    "grey": NSColor(white: 0.7, alpha: 1), "black": NSColor(white: 0.08, alpha: 1), "cyan": NSColor(red: 0.3, green: 0.9, blue: 0.95, alpha: 1),
]

func parseColor(_ s: String?) -> NSColor {
    guard let s = s?.lowercased() else { return .white }
    if let c = namedColors[s] { return c }
    let hex = s.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return .white }
    return NSColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
}

private func textShadow(_ blur: CGFloat = 8) -> NSShadow {
    let s = NSShadow(); s.shadowColor = NSColor.black.withAlphaComponent(0.9); s.shadowBlurRadius = blur; s.shadowOffset = .zero
    return s
}

// MARK: - Chat

final class ChatCaption: CaptionStyle {
    static let shared = ChatCaption()
    private struct Msg { var me: Bool; var text: String; var time = Date() }
    private var msgs: [Msg] = []
    private let panel = overlayPanel(.zero)
    private let label = NSTextField(labelWithString: "")
    private var hideTimer: Timer?
    private let meColor = NSColor(red: 1, green: 0.24, blue: 0.36, alpha: 1)   // Snapchat-ish red
    private let maxMsgs = 8

    private init() {
        label.isBezeled = false; label.drawsBackground = false; label.isEditable = false; label.isSelectable = false
        label.lineBreakMode = .byWordWrapping; label.maximumNumberOfLines = 0; label.cell?.wraps = true
        panel.contentView?.addSubview(label)
    }

    private func render() {
        msgs.removeAll { Date().timeIntervalSince($0.time) > 300 }   // forget after 5 min
        if msgs.count > maxMsgs { msgs.removeFirst(msgs.count - maxMsgs) }
        let size = CGFloat(loadConfig().captionSize ?? 30) * 0.57
        let out = NSMutableAttributedString()
        for (i, m) in msgs.enumerated() {
            let p = NSMutableParagraphStyle(); p.paragraphSpacingBefore = i == 0 ? 0 : 12; p.headIndent = 10; p.firstLineHeadIndent = 0
            out.append(NSAttributedString(string: (i == 0 ? "" : "\n") + (m.me ? "ME" : "CLAUDE") + "\n", attributes: [
                .font: NSFont.systemFont(ofSize: max(10, size * 0.68), weight: .heavy),
                .foregroundColor: m.me ? meColor : accent, .kern: 0.8, .shadow: textShadow(6), .paragraphStyle: p]))
            let tp = NSMutableParagraphStyle(); tp.firstLineHeadIndent = 10; tp.headIndent = 10; tp.lineSpacing = 2
            out.append(NSAttributedString(string: m.text.isEmpty ? "…" : m.text, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.white,
                .shadow: textShadow(), .paragraphStyle: tp]))
        }
        label.attributedStringValue = out
        let vf = cursorScreen().visibleFrame
        let w: CGFloat = min(440, vf.width * 0.4)
        var h = ceil(out.boundingRect(with: NSSize(width: w - 20, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 8
        while h > vf.height * 0.7, msgs.count > 1 { msgs.removeFirst(); render(); return }
        h = max(h, 1)
        panel.setFrame(NSRect(x: vf.minX + 24, y: vf.minY + vf.height * 0.12, width: w, height: h + 20), display: false)
        label.frame = NSRect(x: 10, y: 10, width: w - 20, height: h)
        hideTimer?.invalidate()
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
    }

    private func setMe(_ t: String) {
        if let last = msgs.last, last.me, msgs.count > 0 { msgs[msgs.count - 1].text = t } else { msgs.append(Msg(me: true, text: t)) }
    }
    private func setClaude(_ t: String) {
        if let last = msgs.last, !last.me { msgs[msgs.count - 1].text = t } else { msgs.append(Msg(me: false, text: t)) }
    }
    private func fadeLater(_ s: Double) {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: s, repeats: false) { [weak self] _ in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.6; self.panel.animator().alphaValue = 0 },
                                                 completionHandler: { if self.panel.alphaValue == 0 { self.panel.orderOut(nil) } })
        }
    }

    func listening(_ heard: String, prompt: String?) {
        // Show Claude's question once (not again for every partial transcript), then your live answer.
        if let prompt, msgs.last(where: { !$0.me })?.text != prompt { msgs.append(Msg(me: false, text: prompt)) }
        setMe(heard)
        render(); Glow.shared.set(.listening)
    }
    func thinking(_ heard: String, tag: String) { setMe(heard); msgs.append(Msg(me: false, text: "")); render(); Glow.shared.set(.working) }
    func say(_ text: String, hold: Bool) { setClaude(text); render(); Glow.shared.set(hold ? .listening : .off); if !hold { fadeLater(14) } }
    func stream(_ text: String) { setClaude(text); render() }
    func streamDone(_ text: String, hold: Bool) { say(text, hold: hold) }
    func hide() {
        if let last = msgs.last, last.text.isEmpty || last.me { msgs.removeLast() }
        Glow.shared.set(.off); fadeLater(0)
    }
    func close() { panel.orderOut(nil) }
    func clear() { msgs.removeAll(); panel.orderOut(nil) }
    func reshow() { if !msgs.isEmpty { render(); fadeLater(14) } }
}

/// Captions hidden: keep the glow (so you still see it heard you) and remember chat messages.
final class HiddenCaption: CaptionStyle {
    static let shared = HiddenCaption()
    func listening(_ heard: String, prompt: String?) { Glow.shared.set(.listening) }
    func thinking(_ heard: String, tag: String) { Glow.shared.set(.working) }
    func say(_ text: String, hold: Bool) { Glow.shared.set(hold ? .listening : .off) }
    func stream(_ text: String) {}
    func streamDone(_ text: String, hold: Bool) { Glow.shared.set(hold ? .listening : .off) }
    func hide() { Glow.shared.set(.off) }
    func close() {}
}

/// Small always-there button under the chat: eye.slash hides captions, bubble shows them again.
final class CaptionToggle: NSObject {
    static let shared = CaptionToggle()
    private let panel: NSPanel
    private let button = NSButton()

    private override init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 30, height: 30),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        button.frame = NSRect(x: 2, y: 2, width: 26, height: 26)
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 13
        button.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
        button.contentTintColor = NSColor.white.withAlphaComponent(0.85)
        button.target = self; button.action = #selector(toggle)
        panel.contentView?.addSubview(button)
    }

    /// Shown only with the chat style.
    func update() {
        let cfg = loadConfig()
        let hidden = cfg.captionsHidden == true
        guard cfg.captionStyle == "chat" || hidden else { panel.orderOut(nil); return }   // always a way back
        button.image = NSImage(systemSymbolName: hidden ? "text.bubble" : "eye.slash", accessibilityDescription: hidden ? "Show chat" : "Hide chat")
        button.toolTip = hidden ? "Show chat" : "Hide chat"
        let vf = cursorScreen().visibleFrame
        panel.setFrameOrigin(NSPoint(x: vf.minX + 28, y: vf.minY + vf.height * 0.12 - 30))
        panel.orderFrontRegardless()
    }

    @objc private func toggle() { Caption.shared.setHidden(loadConfig().captionsHidden != true) }
}

// MARK: - Mini

private final class PassThroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // let the window background take the drag
}

final class MiniCaption: NSObject, CaptionStyle, NSWindowDelegate {
    static let shared = MiniCaption()
    private let panel: NSPanel
    private let label = PassThroughLabel(labelWithString: "")
    private var dimTimer: Timer?
    private var heard = "", reply = "", tag = ""

    private override init() {
        panel = overlayPanel(NSRect(x: 0, y: 0, width: 320, height: 40))
        super.init()
        panel.ignoresMouseEvents = false
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = NSColor(white: 0, alpha: 0.02)   // invisible, but grabbable
        panel.delegate = self
        label.isBezeled = false; label.drawsBackground = false; label.isEditable = false; label.isSelectable = false
        label.lineBreakMode = .byWordWrapping; label.maximumNumberOfLines = 6; label.cell?.wraps = true
        panel.contentView?.addSubview(label)
    }

    private func render(dim: Bool = false) {
        let cfg = loadConfig()
        let color = parseColor(cfg.captionColor)
        let size = max(9, CGFloat(cfg.captionSize ?? 30) * 0.4)
        let out = NSMutableAttributedString()
        let font = NSFont.monospacedSystemFont(ofSize: size, weight: .medium)
        if !heard.isEmpty || !tag.isEmpty {
            out.append(NSAttributedString(string: "› " + heard + (tag.isEmpty ? "" : "  " + tag) + (reply.isEmpty ? "" : "\n"),
                                          attributes: [.font: font, .foregroundColor: color.withAlphaComponent(0.6), .shadow: textShadow(4)]))
        }
        out.append(NSAttributedString(string: reply.isEmpty && heard.isEmpty && tag.isEmpty ? "● clarvis" : reply,
                                      attributes: [.font: font, .foregroundColor: color, .shadow: textShadow(4)]))
        label.attributedStringValue = out
        let w: CGFloat = 340
        let h = ceil(out.boundingRect(with: NSSize(width: w - 12, height: 2000), options: [.usesLineFragmentOrigin]).height) + 4
        let vf = cursorScreen().visibleFrame
        let origin = NSPoint(x: cfg.miniX ?? Double(vf.maxX - w - 16), y: cfg.miniY ?? Double(vf.maxY - 60))
        // Keep the top edge where you dragged it as the text grows.
        panel.setFrame(NSRect(x: origin.x, y: origin.y - (h + 12) + 40, width: w, height: h + 12), display: false)
        label.frame = NSRect(x: 6, y: 6, width: w - 12, height: h)
        panel.orderFrontRegardless()
        panel.alphaValue = dim ? 0.45 : 1
        dimTimer?.invalidate()
        if !dim, tag.isEmpty, !reply.isEmpty {
            dimTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
                NSAnimationContext.runAnimationGroup { $0.duration = 0.8; self?.panel.animator().alphaValue = 0.45 }
            }
        }
    }

    func show() { render(dim: !reply.isEmpty) }
    func windowDidMove(_ n: Notification) {
        var cfg = loadConfig()
        cfg.miniX = Double(panel.frame.minX)
        cfg.miniY = Double(panel.frame.maxY - 40)
        saveConfig(cfg)
    }

    func listening(_ h: String, prompt: String?) { heard = h; tag = h.isEmpty ? "listening" : ""; if let prompt { reply = prompt }; render(); Glow.shared.set(.listening) }
    func thinking(_ h: String, tag t: String) { heard = h; tag = t.lowercased(); reply = ""; render(); Glow.shared.set(.working) }
    func say(_ text: String, hold: Bool) { tag = hold ? "listening" : ""; reply = text; render(); Glow.shared.set(hold ? .listening : .off) }
    func stream(_ text: String) { tag = "writing"; reply = text; render() }
    func streamDone(_ text: String, hold: Bool) { say(text, hold: hold) }
    func hide() { tag = ""; if reply.isEmpty { heard = "" }; Glow.shared.set(.off); render(dim: true) }
    func close() { panel.orderOut(nil) }
}
