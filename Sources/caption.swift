// On-screen feedback, no sounds:
//  - Caption: backgroundless floating text. What you said (small mono, dim) and Claude's reply
//    (large), revealed word by word at speaking pace, then faded out. Click-through, every Space.
//  - Glow: a thin light around the screen edge. White while listening, pulsing orange while working.
import AppKit
import QuartzCore

let accent = NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1)   // Claude orange

func cursorScreen() -> NSScreen {
    NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main!
}

func overlayPanel(_ rect: NSRect) -> NSPanel {
    let p = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    p.ignoresMouseEvents = true
    p.level = .statusBar
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    p.alphaValue = 0
    return p
}

// MARK: - Glow

final class Glow {
    static let shared = Glow()
    enum Mode { case off, listening, working }
    private let panel = overlayPanel(.zero)
    private let ring = CALayer()

    private init() {
        let v = NSView()
        v.wantsLayer = true
        panel.contentView = v
        ring.borderWidth = 4
        ring.cornerRadius = 12
        ring.shadowOffset = .zero
        ring.shadowRadius = 14
        ring.shadowOpacity = 1
        v.layer?.addSublayer(ring)
    }

    func set(_ mode: Mode) {
        // Settings → Screen edge glow: Off hides the outline entirely.
        guard mode == .off || loadConfig().glow != false else { panel.orderOut(nil); return }
        guard mode != .off else {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; panel.animator().alphaValue = 0 },
                                                 completionHandler: { [weak self] in
                guard let self, self.panel.alphaValue == 0 else { return }
                self.panel.orderOut(nil); self.ring.removeAllAnimations()
            })
            return
        }
        let f = cursorScreen().frame
        panel.setFrame(f, display: false)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.frame = CGRect(origin: .zero, size: f.size).insetBy(dx: 1, dy: 1)
        let c = (mode == .listening ? NSColor(red: 0.35, green: 0.67, blue: 1, alpha: 1) : accent).cgColor
        ring.borderColor = c
        ring.shadowColor = c
        CATransaction.commit()
        ring.removeAllAnimations()
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = mode == .listening ? 0.75 : 0.25
        pulse.toValue = 1
        pulse.duration = mode == .listening ? 1.2 : 0.7
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ring.add(pulse, forKey: "pulse")
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
    }
}

// MARK: - Caption

final class Caption {
    static let shared = Caption()

    /// The non-classic style in use, if any (config captionStyle).
    var alt: CaptionStyle? {
        if loadConfig().captionsHidden == true { return HiddenCaption.shared }
        switch loadConfig().captionStyle {
        case "chat": return ChatCaption.shared
        case "mini": return MiniCaption.shared
        default: return nil
        }
    }

    /// Call after changing captionStyle: closes the other styles' windows.
    func applyStyle() {
        panel.orderOut(nil); ChatCaption.shared.close(); MiniCaption.shared.close()
        let cfg = loadConfig()
        if cfg.captionStyle == "mini", cfg.captionsHidden != true { MiniCaption.shared.show() }
        CaptionToggle.shared.update()
    }

    private var lastShown = ""

    /// ⌥⇧H: hide or show captions in every style. Showing again brings back the latest reply.
    func toggleHidden() {
        let hide = loadConfig().captionsHidden != true
        setHidden(hide)
        if !hide, loadConfig().captionStyle != "chat", !lastShown.isEmpty { say(lastShown) }
    }

    /// The little eye button / "hide the chat": hides captions without changing the style.
    func setHidden(_ hidden: Bool) {
        var cfg = loadConfig(); cfg.captionsHidden = hidden; saveConfig(cfg)
        applyStyle()
        if !hidden, cfg.captionStyle == "chat" { ChatCaption.shared.reshow() }
    }

    private let panel = overlayPanel(NSRect(x: 0, y: 0, width: 900, height: 200))
    private let main = NSTextField(labelWithString: "")
    private let sub = NSTextField(labelWithString: "")
    private var revealTimer: Timer?
    private var hideTimer: Timer?
    private var words: [String] = []
    private var shown = 0

    /// Seconds per word while revealing (about the pace of speech). Swap for TTS word timings later.
    var secondsPerWord = 0.28
    /// Reply text size (config captionSize, "make the text smaller").
    var fontSize: CGFloat { CGFloat(loadConfig().captionSize ?? 30) }

    private init() {
        for f in [main, sub] {
            f.isBezeled = false; f.drawsBackground = false; f.isEditable = false; f.isSelectable = false
            f.alignment = .center
            f.lineBreakMode = .byWordWrapping
            f.maximumNumberOfLines = 0
            f.cell?.wraps = true
            panel.contentView?.addSubview(f)
        }
    }

    private func shadow(_ blur: CGFloat, _ alpha: CGFloat) -> NSShadow {
        let s = NSShadow()
        s.shadowColor = NSColor.black.withAlphaComponent(alpha)
        s.shadowBlurRadius = blur
        s.shadowOffset = .zero
        return s
    }

    private func paragraph() -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        p.lineSpacing = 4
        return p
    }

    private func mainText(_ revealed: Int) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        for (i, w) in words.enumerated() {
            let visible = i < revealed
            out.append(NSAttributedString(string: (i == 0 ? "" : " ") + w, attributes: [
                .font: font,
                .foregroundColor: visible ? NSColor.white : NSColor.clear,
                .shadow: shadow(visible ? 10 : 0, visible ? 0.9 : 0),
                .kern: -0.2,
                .paragraphStyle: paragraph(),
            ]))
        }
        return out
    }

    private func subText(_ s: String, tag: String? = nil) -> NSAttributedString {
        let font = NSFont.monospacedSystemFont(ofSize: max(11, fontSize * 0.5), weight: .medium)
        let out = NSMutableAttributedString(string: s, attributes: [
            .font: font,
            .foregroundColor: NSColor.white.withAlphaComponent(0.75),
            .shadow: shadow(6, 0.9),
            .kern: 0.4,
            .paragraphStyle: paragraph(),
        ])
        if let tag {
            out.append(NSAttributedString(string: "  " + tag, attributes: [
                .font: font, .foregroundColor: accent, .shadow: shadow(6, 0.9), .kern: 1.2, .paragraphStyle: paragraph(),
            ]))
        }
        return out
    }

    private func layout() {
        let vf = cursorScreen().visibleFrame
        let width = min(980, vf.width - 80)
        let inner = width - 40
        func height(_ s: NSAttributedString) -> CGFloat {
            s.length == 0 ? 0 : ceil(s.boundingRect(with: NSSize(width: inner, height: 10_000),
                                                    options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 6
        }
        let mh = height(main.attributedStringValue), sh = height(sub.attributedStringValue)
        let gap: CGFloat = (mh > 0 && sh > 0) ? 10 : 0
        panel.setFrame(NSRect(x: vf.midX - width / 2, y: vf.minY + vf.height * 0.08,
                              width: width, height: mh + sh + gap + 40), display: false)
        main.frame = NSRect(x: 20, y: 20, width: inner, height: mh)
        sub.frame = NSRect(x: 20, y: 20 + mh + gap, width: inner, height: sh)
    }

    private func appear() {
        hideTimer?.invalidate()
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
    }

    // MARK: API (main thread)

    /// Live transcript while you talk.
    func listening(_ heard: String, prompt: String? = nil) {
        if let a = alt { a.listening(heard, prompt: prompt); return }
        revealTimer?.invalidate()
        words = prompt.map { $0.split(separator: " ").map(String.init) } ?? []
        main.attributedStringValue = mainText(words.count)
        sub.attributedStringValue = heard.isEmpty ? subText("", tag: "LISTENING") : subText("› " + heard)
        layout(); appear()
        Glow.shared.set(.listening)
    }

    /// Working on it: keeps what you said, tagged.
    func thinking(_ heard: String, tag: String = "THINKING") {
        if let a = alt { a.thinking(heard, tag: tag); return }
        revealTimer?.invalidate()
        words = []
        main.attributedStringValue = NSAttributedString()
        sub.attributedStringValue = subText("› " + heard, tag: tag)
        layout(); appear()
        Glow.shared.set(.working)
    }

    /// Claude's reply, revealed word by word, then faded out (unless `hold`, e.g. waiting for an answer).
    func say(_ text: String, hold: Bool = false) {
        lastShown = text
        if let a = alt { a.say(text, hold: hold); return }
        revealTimer?.invalidate()
        Glow.shared.set(hold ? .listening : .off)
        words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        shown = 0
        if hold { sub.attributedStringValue = subText("", tag: "LISTENING") }
        else if sub.attributedStringValue.string.contains("THINKING") || sub.attributedStringValue.string.contains("WORKING") {
            let s = sub.attributedStringValue.string
            sub.attributedStringValue = subText(s.components(separatedBy: "  ").first ?? s)
        }
        main.attributedStringValue = mainText(words.count)   // lay out the full text once: no reflow
        layout()
        main.attributedStringValue = mainText(0)
        appear()
        revealTimer = Timer.scheduledTimer(withTimeInterval: secondsPerWord, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.shown += 1
            self.main.attributedStringValue = self.mainText(self.shown)
            if self.shown >= self.words.count {
                t.invalidate()
                if !hold { self.scheduleHide(after: max(3, Double(self.words.count) * 0.15)) }
            }
        }
    }

    /// Live text while Claude is still writing: everything received so far, shown at once.
    func stream(_ text: String) {
        if let a = alt { a.stream(text); return }
        revealTimer?.invalidate()
        words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        shown = words.count
        let st = sub.attributedStringValue.string
        if !st.contains("WRITING") {
            sub.attributedStringValue = subText(st.components(separatedBy: "  ").first ?? st, tag: "WRITING")
        }
        main.attributedStringValue = mainText(shown)
        layout(); appear()
    }

    /// Claude finished: show the final text (it can differ from the stream after tool use) and fade,
    /// or hold it up when it's a question waiting for an answer.
    func streamDone(_ text: String, hold: Bool) {
        lastShown = text
        if let a = alt { a.streamDone(text, hold: hold); return }
        revealTimer?.invalidate()
        words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        shown = words.count
        main.attributedStringValue = mainText(shown)
        let st = sub.attributedStringValue.string
        sub.attributedStringValue = hold ? subText("", tag: "LISTENING") : subText(st.components(separatedBy: "  ").first ?? st)
        layout(); appear()
        Glow.shared.set(hold ? .listening : .off)
        if !hold { scheduleHide(after: max(3.5, Double(words.count) * 0.2)) }
    }

    var revealSeconds: Double { Double(words.count) * secondsPerWord }

    func hide() {
        if let a = alt { a.hide(); return }
        revealTimer?.invalidate()
        Glow.shared.set(.off)
        scheduleHide(after: 0)
    }

    private func scheduleHide(after delay: Double) {
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.5; self.panel.animator().alphaValue = 0 },
                                                 completionHandler: { if self.panel.alphaValue == 0 { self.panel.orderOut(nil) } })
        }
    }
}
