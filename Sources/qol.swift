// Quality of life: last/recent answers (repeat, copy), clipboard-aware requests, start at login,
// and a notification when a long task finishes.
import AppKit
import ServiceManagement
import UserNotifications

// MARK: - Recent answers

struct Exchange { let question: String; let answer: String; let time: Date }

final class Recent {
    static let shared = Recent()
    private let lock = NSLock()
    private var items: [Exchange] = []

    func add(_ q: String, _ a: String) {
        guard !a.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        items.append(Exchange(question: q, answer: a, time: Date()))
        if items.count > 10 { items.removeFirst(items.count - 10) }
    }
    var last: Exchange? { lock.lock(); defer { lock.unlock() }; return items.last }
    var all: [Exchange] { lock.lock(); defer { lock.unlock() }; return items.reversed() }
}

func copyToClipboard(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}

/// The question as the user said it (strips the bracketed instructions Clarvis adds).
func plainQuestion(_ text: String) -> String {
    var t = text
    while t.hasPrefix("["), let end = t.firstIndex(of: "]") { t = String(t[t.index(after: end)...]).trimmingCharacters(in: .whitespaces) }
    return t.isEmpty ? "screen snip" : t
}

// MARK: - Clipboard-aware requests

/// "explain what I copied", "fix the clipboard", "translate this text I copied" → attach the clipboard.
func withClipboard(_ cmd: String, _ c: String) -> String {
    let triggers = ["clipboard", "what i copied", "i just copied", "the copied", "this copied", "what's copied", "whats copied"]
    guard triggers.contains(where: c.contains),
          let clip = NSPasteboard.general.string(forType: .string), !clip.isEmpty else { return cmd }
    let cut = clip.count > 6000 ? String(clip.prefix(6000)) + "\n[…cut]" : clip
    return "[The user's clipboard contains:\n\(cut)\n] " + cmd
}

// MARK: - Start at login

enum LoginItem {
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { log("login item: \(error.localizedDescription)") }
    }
}

// MARK: - Notification when a long task finishes

enum Notify {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
    /// Posted when a request took a while, so you can look away while Claude works.
    static func done(_ question: String, _ answer: String) {
        let c = UNMutableNotificationContent()
        c.title = "Clarvis"
        c.subtitle = String(question.prefix(80))
        c.body = String(answer.prefix(240))
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}
