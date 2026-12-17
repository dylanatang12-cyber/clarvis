// ⌘⇧N: drag a box on screen; Claude looks at just that region and helps with whatever it shows,
// without needing a voice command (handy when the room is too noisy to be heard).
import AppKit
import Carbon

let snipDir = dataDir + "/snips"

/// System-wide hot keys (Carbon, no extra permission): ⌘⇧N snip, ⌥⇧H captions, ⌥⇧X stop, ⌥⇧Space talk.
final class SnipHotKey {
    static let shared = SnipHotKey()
    private var refs: [EventHotKeyRef?] = []
    var onPress: () -> Void = {}          // ⌘⇧N
    var onToggleCaptions: () -> Void = {} // ⌥⇧H
    var onStop: () -> Void = {}           // ⌥⇧X
    var onListen: () -> Void = {}         // ⌥⇧Space
    var onPause: () -> Void = {}          // ⌥⇧P

    func register() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            DispatchQueue.main.async {
                switch hk.id {
                case 2: SnipHotKey.shared.onToggleCaptions()
                case 3: SnipHotKey.shared.onStop()
                case 4: SnipHotKey.shared.onListen()
                case 5: SnipHotKey.shared.onPause()
                default: SnipHotKey.shared.onPress()
                }
            }
            return noErr
        }, 1, &spec, nil, nil)
        for (id, key, mods, name) in [(UInt32(1), kVK_ANSI_N, cmdKey | shiftKey, "⌘⇧N snip"),
                                      (UInt32(2), kVK_ANSI_H, optionKey | shiftKey, "⌥⇧H captions"),
                                      (UInt32(3), kVK_ANSI_X, optionKey | shiftKey, "⌥⇧X stop"),
                                      (UInt32(4), kVK_Space, optionKey | shiftKey, "⌥⇧Space talk"),
                                      (UInt32(5), kVK_ANSI_P, optionKey | shiftKey, "⌥⇧P pause")] {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(key), UInt32(mods), EventHotKeyID(signature: OSType(0x434C_5256), id: id),
                                             GetApplicationEventTarget(), 0, &ref)
            refs.append(ref)
            log(status == noErr ? "hotkey: \(name)" : "hotkey: couldn't register \(name) (\(status))")
        }
    }
}

/// Lets the user drag a box (the system crosshair, Esc cancels) and returns the saved PNG path.
func captureRegion() -> String? {
    try? FileManager.default.createDirectory(atPath: snipDir, withIntermediateDirectories: true)
    let path = snipDir + "/snip-\(Int(Date().timeIntervalSince1970)).png"
    _ = run("/usr/sbin/screencapture", ["-i", "-s", "-x", path])
    return FileManager.default.fileExists(atPath: path) ? path : nil
}

/// What Claude is told when it gets a snip with no words.
func snipPrompt(_ path: String) -> String {
    """
    [Screen snip, no words: the user pressed ⌘⇧N and selected part of their screen instead of speaking \
    (it may be too noisy to talk). The selection is saved at \(path); Read it. Work out what they most \
    likely want help with and just do it without asking: solve the problem or question shown (give the \
    answer, then the key step), explain what it is, fix the error, translate it, summarize it, or say \
    what to do next. If it's ambiguous, pick the most useful interpretation. Keep the spoken reply to a \
    few short sentences\(notesHint).]
    """
}
