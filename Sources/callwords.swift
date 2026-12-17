// Call words window: the words that wake Clarvis, with add / remove. Misheard variants
// ("clod", "tender ai") live in config.wakeAliases and are matched but not listed here.
import AppKit

final class CallWordsWindow: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    static let shared = CallWordsWindow()
    private var window: NSWindow?
    private let list = NSStackView()
    private let field = NSTextField()
    private let hint = NSTextField(labelWithString: "")

    func show() {
        installEditMenu()
        if window == nil { build() }
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(field)
    }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 420),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Call words"
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.delegate = self
        let v = NSView(frame: w.contentRect(forFrameRect: w.frame))

        let intro = NSTextField(wrappingLabelWithString: "Start what you say with any of these to wake Clarvis, like “Claude, open Canvas”. Phrases of a few words work too.")
        intro.font = .systemFont(ofSize: 12)
        intro.textColor = .secondaryLabelColor
        intro.frame = NSRect(x: 20, y: 360, width: 340, height: 44)
        v.addSubview(intro)

        let scroll = NSScrollView(frame: NSRect(x: 20, y: 96, width: 340, height: 256))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 0
        list.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        let doc = FlippedView(frame: NSRect(x: 0, y: 0, width: 336, height: 252))
        doc.addSubview(list)
        scroll.documentView = doc
        v.addSubview(scroll)

        field.placeholderString = "Add a call word, like Jarvis"
        field.frame = NSRect(x: 20, y: 56, width: 262, height: 24)
        field.delegate = self
        field.target = self; field.action = #selector(add)
        v.addSubview(field)
        let addButton = NSButton(title: "Add", target: self, action: #selector(add))
        addButton.bezelStyle = .rounded
        addButton.keyEquivalent = "\r"
        addButton.frame = NSRect(x: 288, y: 52, width: 76, height: 32)
        v.addSubview(addButton)

        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 20, y: 22, width: 340, height: 18)
        v.addSubview(hint)

        w.contentView = v
        w.center()
        window = w
    }

    private func reload() {
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let words = callWords(loadConfig())
        for (i, word) in words.enumerated() {
            let row = NSView(frame: NSRect(x: 0, y: 0, width: 336, height: 30))
            let label = NSTextField(labelWithString: word.split(separator: " ").map { ["ai", "gpt", "ok"].contains(String($0)) ? $0.uppercased() : $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " "))
            label.font = .systemFont(ofSize: 14)
            label.frame = NSRect(x: 12, y: 6, width: 250, height: 18)
            row.addSubview(label)
            let remove = NSButton(title: "Remove", target: self, action: #selector(remove(_:)))
            remove.bezelStyle = .inline
            remove.controlSize = .small
            remove.tag = i
            remove.isEnabled = words.count > 1   // always keep at least one
            remove.frame = NSRect(x: 262, y: 4, width: 66, height: 22)
            row.addSubview(remove)
            row.translatesAutoresizingMaskIntoConstraints = false
            row.widthAnchor.constraint(equalToConstant: 336).isActive = true
            row.heightAnchor.constraint(equalToConstant: 30).isActive = true
            list.addArrangedSubview(row)
        }
        let h = max(252, CGFloat(words.count) * 30 + 8)
        list.frame = NSRect(x: 0, y: 0, width: 336, height: h)
        list.superview?.frame = NSRect(x: 0, y: 0, width: 336, height: h)
        hint.stringValue = "\(words.count) call word\(words.count == 1 ? "" : "s"). Mishearings are handled for you."
    }

    @objc private func add() {
        let w = normalize(field.stringValue)
        guard !w.isEmpty else { return }
        var cfg = loadConfig()
        if !cfg.wakeWords.contains(w) { cfg.wakeWords.append(w) }
        saveConfig(cfg)
        field.stringValue = ""
        reload()
        hint.stringValue = "Added “\(w)”."
    }

    @objc private func remove(_ b: NSButton) {
        let words = callWords(loadConfig())
        guard b.tag < words.count, words.count > 1 else { return }
        let w = words[b.tag]
        var cfg = loadConfig()
        cfg.wakeWords.removeAll { $0 == w || (w == "claude" && defaultAliases.contains($0)) }
        saveConfig(cfg)
        reload()
        hint.stringValue = "Removed “\(w)”."
    }
}

private final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Menu-bar apps have no Edit menu, so ⌘C/⌘V/⌘A don't work in text fields without this.
func installEditMenu() {
    guard NSApp.mainMenu == nil || NSApp.mainMenu?.item(withTitle: "Edit") == nil else { return }
    let main = NSApp.mainMenu ?? NSMenu()
    let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = edit
    main.addItem(editItem)
    NSApp.mainMenu = main
}
