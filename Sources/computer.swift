// Claude's computer: a headless Chrome that Clarvis owns (remote debugging on 127.0.0.1:9333,
// profile ~/.clarvis/claude-browser). Claude drives it through Playwright MCP over CDP; the
// viewer window shows it live by polling screenshots of the active tab.
import AppKit

let cdpPort = 9333
let cdpBase = "http://127.0.0.1:\(cdpPort)"
let chromePath = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

private func httpGet(_ url: String, timeout: Double = 1.5) -> Data? {
    guard let u = URL(string: url) else { return nil }
    var req = URLRequest(url: u); req.timeoutInterval = timeout
    let sem = DispatchSemaphore(value: 0)
    var out: Data?
    URLSession.shared.dataTask(with: req) { d, r, _ in
        if (r as? HTTPURLResponse)?.statusCode == 200 { out = d }
        sem.signal()
    }.resume()
    sem.wait()
    return out
}

/// Starts Claude's Chrome if it isn't running. Safe to call from any thread.
@discardableResult func ensureClaudeChrome() -> Bool {
    if httpGet(cdpBase + "/json/version") != nil { return true }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: chromePath)
    p.arguments = ["--headless=new", "--remote-debugging-port=\(cdpPort)", "--remote-debugging-address=127.0.0.1",
                   "--user-data-dir=\(dataDir)/claude-browser", "--window-size=1280,800",
                   "--no-first-run", "--no-default-browser-check", "about:blank"]
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { log("claude chrome failed: \(error)"); return false }
    for _ in 0..<40 { usleep(150_000); if httpGet(cdpBase + "/json/version") != nil { log("claude chrome up"); return true } }
    log("claude chrome did not start"); return false
}

/// The tab Claude is most likely using: first real page in Chrome's list (most recently active first).
private func activeTarget() -> (ws: String, url: String, title: String)? {
    guard let d = httpGet(cdpBase + "/json/list"),
          let list = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return nil }
    let pages = list.filter { $0["type"] as? String == "page" && $0["webSocketDebuggerUrl"] != nil }
    let pick = pages.first { ($0["url"] as? String) != "about:blank" } ?? pages.first
    guard let p = pick, let ws = p["webSocketDebuggerUrl"] as? String else { return nil }
    return (ws, p["url"] as? String ?? "", p["title"] as? String ?? "")
}

final class ComputerViewer: NSObject, NSWindowDelegate {
    static let shared = ComputerViewer()
    private var window: NSWindow?
    private let image = NSImageView()
    private let status = NSTextField(labelWithString: "")
    private var timer: Timer?
    private var socket: URLSessionWebSocketTask?
    private var socketURL = ""
    private var busy = false
    private var msgId = 0

    func show() {
        DispatchQueue.global().async { ensureClaudeChrome() }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Claude's computer"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.backgroundColor = NSColor(white: 0.08, alpha: 1)
            w.contentAspectRatio = NSSize(width: 1280, height: 800 + 44)
            w.delegate = self
            let v = NSView(frame: w.contentRect(forFrameRect: w.frame))
            image.imageScaling = .scaleProportionallyUpOrDown
            image.frame = NSRect(x: 0, y: 24, width: v.bounds.width, height: v.bounds.height - 52)
            image.autoresizingMask = [.width, .height]
            status.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
            status.textColor = NSColor.white.withAlphaComponent(0.6)
            status.lineBreakMode = .byTruncatingMiddle
            status.frame = NSRect(x: 12, y: 4, width: v.bounds.width - 24, height: 16)
            status.autoresizingMask = [.width]
            v.addSubview(image); v.addSubview(status)
            w.contentView = v
            let vf = cursorScreen().visibleFrame
            w.setFrameOrigin(NSPoint(x: vf.minX + 28, y: vf.maxY - 640 - 28))
            window = w
        }
        status.stringValue = "Connecting…"
        window?.orderFrontRegardless()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in self?.tick() }
    }

    func hide() { window?.orderOut(nil); stop() }
    var isOpen: Bool { window?.isVisible ?? false }
    func windowWillClose(_ n: Notification) { stop() }

    private func stop() { timer?.invalidate(); timer = nil; socket?.cancel(); socket = nil; socketURL = "" }

    private func tick() {
        guard !busy else { return }
        busy = true
        DispatchQueue.global().async { [weak self] in
            guard let self else { return }
            guard let t = activeTarget() else {
                DispatchQueue.main.async { self.status.stringValue = "Claude's computer is idle (no page open)"; self.busy = false }
                return
            }
            DispatchQueue.main.async {
                self.status.stringValue = (t.title.isEmpty ? "" : t.title + "  ·  ") + t.url
                if self.socketURL != t.ws {
                    self.socket?.cancel()
                    guard let u = URL(string: t.ws) else { self.busy = false; return }
                    self.socket = URLSession.shared.webSocketTask(with: u)
                    self.socket?.maximumMessageSize = 32 << 20
                    self.socket?.resume()
                    self.socketURL = t.ws
                }
                self.capture()
            }
        }
    }

    private func capture() {
        guard let s = socket else { busy = false; return }
        msgId += 1
        let id = msgId
        let msg = #"{"id":\#(id),"method":"Page.captureScreenshot","params":{"format":"jpeg","quality":70}}"#
        s.send(.string(msg)) { [weak self] err in
            guard let self else { return }
            if err != nil { DispatchQueue.main.async { self.socketURL = ""; self.busy = false }; return }
            self.receive(id)
        }
    }

    private func receive(_ id: Int) {
        socket?.receive { [weak self] r in
            guard let self else { return }
            guard case .success(let m) = r else { DispatchQueue.main.async { self.socketURL = ""; self.busy = false }; return }
            var text = ""
            if case .string(let t) = m { text = t } else if case .data(let d) = m { text = String(decoding: d, as: UTF8.self) }
            guard let j = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  j["id"] as? Int == id else { self.receive(id); return }   // skip events / stale replies
            let b64 = (j["result"] as? [String: Any])?["data"] as? String
            let img = b64.flatMap { Data(base64Encoded: $0) }.flatMap { NSImage(data: $0) }
            DispatchQueue.main.async { if let img { self.image.image = img }; self.busy = false }
        }
    }
}
