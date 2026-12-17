// Clarvis — "Claude, open Canvas". Wake-word voice assistant that runs on the
// Claude subscription through the `claude -p` CLI, with voice shortcuts.
import AppKit
import AVFoundation
import Speech

let home = FileManager.default.homeDirectoryForCurrentUser.path
let dataDir = home + "/.clarvis"
let shortcutsPath = dataDir + "/shortcuts.json"
let configPath = dataDir + "/config.json"
let logPath = dataDir + "/clarvis.log"

func log(_ s: String) {
    let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(s)\n"
    FileHandle.standardError.write(line.data(using: .utf8)!)
    if let h = FileHandle(forWritingAtPath: logPath) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile()
    } else { try? line.write(toFile: logPath, atomically: true, encoding: .utf8) }
}

let appID = "dev.clarvis.app"

/// "Default = you@x.com, Profile 2 = …" read from this Mac's Chrome, so nothing is hard-coded.
func chromeProfilesLine() -> String {
    let path = home + "/Library/Application Support/Google/Chrome/Local State"
    guard let d = FileManager.default.contents(atPath: path),
          let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let cache = (j["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]] else { return "(Chrome not found)" }
    return cache.keys.sorted().map { k in
        let i = cache[k]!
        let who = [(i["name"] as? String) ?? "", (i["user_name"] as? String) ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        return "\(k) = \(who)"
    }.joined(separator: "; ")
}

// MARK: - Config

struct Config: Codable {
    var userName: String? = nil    // what Claude calls you (default "the user")
    var wakeWords: [String] = ["claude"]
    var wakeAliases: [String]? = nil   // misheard versions, matched but hidden in the call words window
    var model: String = "haiku"
    var voice: String = "Daniel"
    var claudePath: String = home + "/.local/bin/claude"
    var silenceSeconds: Double = 1.3
    var followUpMinutes: Double = 5
    var debug: Bool? = nil   // true: log transcripts (privacy: writes what the mic hears)
    var taskModel: String? = nil   // model for tasks/research (default "sonnet")
    var effort: String? = nil      // low | medium | high | xhigh | max (nil = CLI default)
    var taskEffort: String? = nil
    var captionSize: Double? = nil // reply text size in points (default 30)
    var captionStyle: String? = nil  // classic | chat | mini
    var captionColor: String? = nil  // mini text color: name (blue, pink…) or #RRGGBB
    var miniX: Double? = nil
    var miniY: Double? = nil
    var captionsHidden: Bool? = nil
    var micDevice: String? = nil     // real mic Clarvis listens to (default "MacBook Pro Microphone")
    var glow: Bool? = nil           // screen-edge outline while listening/working (default on)
    var notifyAfter: Double? = nil  // notify when a request takes longer than this (seconds, default 20; 0 = off)
    var voiceGate: Double? = nil   // min loudness (peak 0…1) for speech to count; quieter = background
    var computer: String? = nil    // "claude" (own background browser, default) | "mine" (your physical screen)
}

struct Shortcut: Codable {
    var phrases: [String]
    var action: String          // chrome | url | app | shell | say
    var url: String?
    var profile: String?        // Chrome profile name, email, or directory ("Profile 2")
    var app: String?
    var command: String?
    var say: String?
}
struct ShortcutFile: Codable { var shortcuts: [Shortcut] }

func defaultShortcuts() -> ShortcutFile {
    ShortcutFile(shortcuts: [
        Shortcut(phrases: ["open github", "github"], action: "url", url: "https://github.com", say: "Opening GitHub."),
    ])
}

func ensureFiles() {
    try? FileManager.default.createDirectory(atPath: dataDir, withIntermediateDirectories: true)
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    if !FileManager.default.fileExists(atPath: shortcutsPath) {
        try? enc.encode(defaultShortcuts()).write(to: URL(fileURLWithPath: shortcutsPath))
    }
    if !FileManager.default.fileExists(atPath: configPath) {
        try? enc.encode(Config()).write(to: URL(fileURLWithPath: configPath))
    }
}

func loadConfig() -> Config {
    guard let d = FileManager.default.contents(atPath: configPath),
          let c = try? JSONDecoder().decode(Config.self, from: d) else { return Config() }
    return c
}

func saveConfig(_ c: Config) {
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try? enc.encode(c).write(to: URL(fileURLWithPath: configPath))
}

func loadShortcuts() -> [Shortcut] {
    guard let d = FileManager.default.contents(atPath: shortcutsPath) else { return [] }
    do { return try JSONDecoder().decode(ShortcutFile.self, from: d).shortcuts }
    catch { log("shortcuts.json is invalid: \(error)"); return [] }
}

// MARK: - Text helpers

func normalize(_ s: String) -> String {
    let lowered = s.lowercased().map { $0.isLetter || $0.isNumber || $0 == " " ? $0 : " " }
    return String(lowered).split(separator: " ").joined(separator: " ")
}

let fillers = ["please", "can you", "could you", "would you", "hey", "uh", "um", "for me", "now", "go ahead and"]
func stripFillers(_ s: String) -> String {
    var t = " " + s + " "
    for f in fillers { t = t.replacingOccurrences(of: " \(f) ", with: " ") }
    return normalize(t)
}

func matchShortcut(_ command: String, _ list: [Shortcut]) -> Shortcut? {
    let c = stripFillers(normalize(command))
    var best: (Shortcut, Int)?
    for s in list {
        for p in s.phrases.map(normalize) where !p.isEmpty {
            let words = p.split(separator: " ").count
            let hit = c == p || (words >= 2 && (" " + c + " ").contains(" " + p + " "))
            if hit && (best == nil || p.count > best!.1) { best = (s, p.count) }
        }
    }
    return best?.0
}

// MARK: - Actions

func run(_ path: String, _ args: [String], cwd: String? = nil, wait: Bool = true) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    p.environment = env
    let out = Pipe(); p.standardOutput = out; p.standardError = out
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, "\(error)") }
    if !wait { return (0, "") }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

/// The Claude request running right now (⌥⇧X stops it) and whether it was stopped on purpose.
var activeClaude: Process?
var requestCancelled = false

/// Runs a process and hands each stdout line to `onLine` as it arrives. Returns the exit code.
func runLines(_ path: String, _ args: [String], cwd: String, onLine: (String) -> Void) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.currentDirectoryURL = URL(fileURLWithPath: cwd)
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    p.environment = env
    let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { log("claude failed to start: \(error)"); return -1 }
    activeClaude = p
    defer { activeClaude = nil }
    var buf = Data()
    let h = out.fileHandleForReading
    while true {
        let chunk = h.availableData
        if chunk.isEmpty { break }
        buf.append(chunk)
        while let nl = buf.firstIndex(of: 0x0A) {
            let line = String(decoding: buf[buf.startIndex..<nl], as: UTF8.self)
            buf.removeSubrange(buf.startIndex...nl)
            if !line.isEmpty { onLine(line) }
        }
    }
    if !buf.isEmpty { onLine(String(decoding: buf, as: UTF8.self)) }
    p.waitUntilExit()
    return p.terminationStatus
}

/// Resolves a Chrome profile given as name ("School"), email, or directory ("Profile 2").
func chromeProfileDir(_ want: String) -> String? {
    let path = home + "/Library/Application Support/Google/Chrome/Local State"
    guard let d = FileManager.default.contents(atPath: path),
          let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let cache = (j["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]]
    else { return nil }
    let w = want.lowercased()
    if cache[want] != nil { return want }
    for (dir, info) in cache where (info["user_name"] as? String)?.lowercased() == w { return dir }
    for (dir, info) in cache where (info["name"] as? String)?.lowercased() == w { return dir }
    return nil
}

func runShortcut(_ s: Shortcut) -> String? {
    switch s.action {
    case "chrome":
        var args = ["-na", "Google Chrome", "--args"]
        if let prof = s.profile {
            if let dir = chromeProfileDir(prof) { args.append("--profile-directory=\(dir)") }
            else { log("Chrome profile not found: \(prof)") }
        }
        if let u = s.url { args.append(u) }
        _ = run("/usr/bin/open", args)
    case "url":
        if let u = s.url { _ = run("/usr/bin/open", [u]) }
    case "app":
        if let a = s.app { _ = run("/usr/bin/open", ["-a", a]) }
    case "shell":
        if let c = s.command { _ = run("/bin/zsh", ["-lc", c], wait: false) }
    default: break
    }
    return s.say
}

// MARK: - Claude

let memoryPath = dataDir + "/memory.md"
let historyPath = dataDir + "/history.jsonl"
let statePath = dataDir + "/state.json"

/// Appends one exchange line to history.jsonl.
func remember(_ role: String, _ text: String) {
    let line: [String: Any] = ["t": ISO8601DateFormatter().string(from: Date()), role: text]
    guard let d = try? JSONSerialization.data(withJSONObject: line), var s = String(data: d, encoding: .utf8) else { return }
    s += "\n"
    if let h = FileHandle(forWritingAtPath: historyPath) { h.seekToEndOfFile(); h.write(Data(s.utf8)); h.closeFile() }
    else { try? s.write(toFile: historyPath, atomically: true, encoding: .utf8) }
}

/// The last few exchanges as text; a request with no reply was cut off (Clarvis quit mid-task).
func recentHistory(_ n: Int = 12) -> String {
    guard let raw = try? String(contentsOfFile: historyPath, encoding: .utf8) else { return "(none yet)" }
    var lines: [String] = []
    var pendingAsk = false
    for l in raw.split(separator: "\n").suffix(n * 2) {
        guard let j = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any] else { continue }
        let t = (j["t"] as? String ?? "").prefix(16).replacingOccurrences(of: "T", with: " ")
        if let you = j["you"] as? String {
            if pendingAsk { lines.append("Clarvis: (never finished; Clarvis was shut down or interrupted)") }
            lines.append("[\(t)] \(loadConfig().userName ?? "User"): \(you)"); pendingAsk = true
        } else if let c = j["clarvis"] as? String { lines.append("Clarvis: \(c)"); pendingAsk = false }
    }
    if pendingAsk { lines.append("Clarvis: (never finished; Clarvis was shut down or interrupted)") }
    return lines.isEmpty ? "(none yet)" : lines.joined(separator: "\n")
}

final class ClaudeBrain {
    var sessionId: String?
    var lastAsk = Date.distantPast

    init() {   // pick the conversation back up after a restart
        if let d = FileManager.default.contents(atPath: statePath),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            sessionId = (j["sessionId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            lastAsk = Date(timeIntervalSince1970: j["lastAsk"] as? Double ?? 0)
        }
    }

    private func saveState() {
        let j: [String: Any] = ["sessionId": sessionId ?? "", "lastAsk": lastAsk.timeIntervalSince1970]
        if let d = try? JSONSerialization.data(withJSONObject: j) { try? d.write(to: URL(fileURLWithPath: statePath)) }
    }

    func ask(_ text: String, task: Bool = false, model forced: String? = nil, effort forcedEffort: String? = nil,
             computer forcedComputer: String? = nil, ephemeral: Bool = false,
             onText: ((String) -> Void)? = nil) -> String {
        let cfg = loadConfig()
        let computer = forcedComputer ?? cfg.computer ?? "claude"
        let name = cfg.userName ?? "the user"
        let extraRules = ""
        let picked = forcedComputer != nil ? "\(name) asked for it" : "their default"
        let computerRules = """
        COMPUTERS: you have two, and can use both.
        1) \(name)'s computer (their physical screen): `clarvis screen` takes a screenshot and prints its path \
        (Read that PNG to look at it); `clarvis click X Y` (add `double` or `right`), `clarvis type "text"`, \
        `clarvis key cmd+l` (or return, tab, esc, up, down, f1…; add `--hold 2` to hold a key, e.g. W to walk in a game), `clarvis scroll down 3`. These are real key presses, so they work in games too. For first-person games (locked mouse): `clarvis look DX DY` turns \
        the camera with real mouse movement (about 5 to 15 counts per degree depending on sensitivity; \
        calibrate with a small turn and a screenshot), `clarvis fire [seconds]` clicks or holds at the \
        crosshair, `clarvis mouse down|up [right]` holds a button (aim, spray), combined with \
        `clarvis key w --hold 1` to move. Each look-and-act step needs a screenshot, so act in short \
        bursts; you can't react in real time. X and Y are pixels in \
        the latest screenshot. Work step by step: screenshot, act, screenshot again to check. This takes \
        over their mouse and keyboard, so be quick.
        2) Your own computer: your own background browser (the mcp__computer tools: navigate, snapshot, \
        click, type, take a screenshot), separate from their screen so they can keep working.
        For this request use \(computer == "mine" ? "\(name.uppercased())'S computer" : "YOUR OWN computer") (\(picked)). \
        Exception: if what they're talking about is clearly on their screen (an app or window they already has \
        open, "my Safari", "this tab", "the game I have open"), use their computer without asking. Never ask \
        which computer to use when the request already tells you; just do it.
        """
        let system = """
        You are Clarvis, \(name)'s voice assistant on their Mac (in the style of JARVIS). Your final reply \
        is shown as on-screen captions (and may be read aloud), so it must be one to three short \
        sentences of plain speech: no markdown, lists, code, emoji or URLs. Be direct and a little dry.
        You can answer questions, do real tasks and research. Use WebSearch and WebFetch to research, \
        Bash to run commands and open apps or sites, and Read/Write/Edit for files. Do the work, then \
        report the outcome briefly. Never delete files, use sudo, or push code; if a request is risky \
        or unclear, say what you would do instead of doing it.
        Memory: you keep long-term memory in \(memoryPath). When \(name) tells you something to remember, \
        or you learn a lasting fact or preference about them, add a short bullet there (never passwords \
        or other secrets). Current contents:
        \((try? String(contentsOfFile: memoryPath, encoding: .utf8)) ?? "(empty)")
        Recent conversation (it survives restarts; if something never finished and they ask again or \
        says "keep going", pick it up):
        \(recentHistory())
        Agents: you can deploy subagents with the Agent tool. Use your judgment: for big, multi-part or \
        parallel work (researching several things at once, a deep investigation) deploy whatever agents \
        help; for quick things don't. If \(name) asks for specific agents (a number, a type, or what each \
        should do), deploy exactly those. Mention briefly how many you used.
        \(extraRules)        To open a site in a specific Chrome profile: \
        `open -na "Google Chrome" --args --profile-directory="<profile dir>" URL`. Profiles on this Mac: \
        \(chromeProfilesLine()).
        Voice shortcuts live in \(shortcutsPath) (JSON; actions: chrome {url, profile}, url {url}, \
        app {app}, shell {command}, plus optional "say"; "phrases" is a list of trigger phrases, \
        lowercase, without the word Claude). When \(name) asks to add, change or remove a shortcut, edit \
        that file and confirm in one sentence; it reloads automatically. If anything needed is unclear \
        (what it should open, the exact site, which Chrome profile, or what phrase to say), do not guess: \
        reply with ONE short question and nothing else. Their spoken answer comes as the next message.
        \(computerRules)
        Messages: even when \(name) asks you to send a text, iMessage, email or DM, first reply with ONE \
        question that names the exact recipient (contact name and number or address) and quotes the exact \
        message, like: Send "…" to Mom (555…)? Only send after they say yes. If the contact is unclear, ask.
        On either computer: never type passwords, payment or ID details. Before anything that sends, \
        posts, buys, submits a form or deletes, stop and ask \(name) first as a one-line question. If a \
        command reports a missing permission, tell them which one. If a site needs them to log in, say so.
        IMPORTANT: a reply that ends in a question mark makes Clarvis listen to the room for an answer \
        without the wake word, so it can catch other people's conversations. Only end with a question \
        when you truly can't continue without their answer. Never end with offers like "Want me to…?" or \
        "Should I…?"; just stop after the answer.
        Asking questions: whenever a request is genuinely ambiguous, reply with a single short question \
        ending in a question mark. Clarvis listens for their answer automatically.
        """
        let model = forced ?? (task ? (cfg.taskModel ?? "sonnet") : cfg.model)
        var args = ["-p", text, "--model", model, "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--append-system-prompt", system, "--add-dir", home, "--strict-mcp-config",
                    "--allowedTools", "Read,Edit,Write,Glob,Grep,WebSearch,WebFetch,Bash,Agent,Task,TodoWrite",
                    "--disallowedTools", "Bash(rm:*),Bash(sudo:*),Bash(git push:*)"]
        do {   // both computers are always available
            let mcp = dataDir + "/mcp/claude-computer.json"
            let server: [String: Any] = ["mcpServers": ["computer": [
                "command": dataDir + "/mcp/node_modules/.bin/playwright-mcp",
                "args": ["--cdp-endpoint", cdpBase, "--output-dir", dataDir + "/claude-browser-out"]]]]
            ensureClaudeChrome()   // Clarvis owns this Chrome so the viewer can watch it
            if let d = try? JSONSerialization.data(withJSONObject: server, options: [.prettyPrinted]) {
                try? d.write(to: URL(fileURLWithPath: mcp))
                args += ["--mcp-config", mcp]
                if let i = args.firstIndex(of: "--allowedTools") { args[i + 1] += ",mcp__computer" }
            }
        }
        log("computer: \(computer)")
        if let e = forcedEffort ?? (task ? (cfg.taskEffort ?? cfg.effort) : cfg.effort) { args += ["--effort", e] }
        if ephemeral {   // background checks: own throwaway session, no history
            args += ["--session-id", UUID().uuidString.lowercased()]
        } else if let sid = sessionId, Date().timeIntervalSince(lastAsk) < cfg.followUpMinutes * 60 {
            args += ["--resume", sid]
        } else {
            let sid = UUID().uuidString.lowercased(); sessionId = sid
            args += ["--session-id", sid]
        }
        if !ephemeral { lastAsk = Date(); saveState(); remember("you", text) }
        log("claude <- \(text.prefix(200))")
        // Stream: text deltas build the live caption; a new message (after a tool call) starts it over.
        var live = "", result = "", lastText = ""
        let code = runLines(cfg.claudePath, args, cwd: dataDir) { line in
            guard let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return }
            switch d["type"] as? String {
            case "stream_event":
                let e = d["event"] as? [String: Any] ?? [:]
                if e["type"] as? String == "message_start" { live = "" }
                if let delta = e["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                   let t = delta["text"] as? String {
                    live += t; lastText = live
                    onText?(live.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            case "result":
                result = d["result"] as? String ?? ""
            default: break
            }
        }
        let reply = (result.isEmpty ? lastText : result).trimmingCharacters(in: .whitespacesAndNewlines)
        log("claude -> (\(code)) \(reply)")
        if code != 0, requestCancelled { return "" }
        if code != 0 { if !ephemeral { sessionId = nil; saveState() }; return "Claude didn't answer. Check the log." }
        if !ephemeral { remember("clarvis", reply); lastAsk = Date(); saveState() }
        return reply.isEmpty ? "Done." : reply
    }
}

/// Shows the line as captions (and reads it aloud in builds with a voice). `hold` keeps it up (waiting for an answer).
func speak(_ text: String, hold: Bool = false) {
    DispatchQueue.main.async { Caption.shared.say(text, hold: hold) }
}

let modelNames: [String: String] = ["haiku": "haiku", "sonnet": "sonnet", "sonic": "sonnet", "opus": "opus",
                                    "fable": "fable", "fabel": "fable"]
let effortNames: [String: String] = ["low": "low", "medium": "medium", "extra high": "xhigh", "x high": "xhigh",
                                     "xhigh": "xhigh", "high": "high", "max": "max", "maximum": "max", "default": "default"]
/// Longest match first, so "extra high" wins over "high".
func findEffort(_ c: String, suffix: String = "") -> String? {
    effortNames.keys.sorted { $0.count > $1.count }.first { (" " + c + " ").contains(" " + $0 + suffix + " ") || (" " + c + " ").contains(" " + $0 + suffix) }
        .map { effortNames[$0]! }
}

/// "on my computer/screen/mac" → mine; "on your computer", "claude's computer", "your browser" → claude.
func pickComputer(_ c: String) -> String? {
    let t = " " + c + " "
    if [" my computer", " my screen", " my mac", " my laptop", " my browser", " my chrome", " my safari", " my window", " my tab",
        " already open", " i have open", " on screen", " in safari", " this tab", " this window"].contains(where: t.contains) { return "mine" }
    if [" your computer", " claude s computer", " claudes computer", " your own computer", " your browser",
        " your screen", " your pc", " own computer", " in the background"].contains(where: t.contains) { return "claude" }
    return nil
}

/// Always-on misheard versions of "Claude" (hidden from the call words list).
let defaultAliases = ["claud", "clod", "cloud", "clyde", "clawed", "claudia"]
/// What the Mac's recognizer hears instead of "Claude".
let claudeMishears: Set<String> = ["clod", "claud", "clawed", "clode", "klod", "klaud", "clawd", "claudes"]
/// Fixes "clod" → "claude" etc. ("cloud" only counts as a wake word, never rewritten mid-sentence).
func fixClaude(_ words: [String]) -> [String] { words.map { claudeMishears.contains($0) ? "claude" : $0 } }
/// Call words the user sees (aliases of Claude hidden).
func callWords(_ cfg: Config) -> [String] {
    let hidden = Set(defaultAliases + Array(claudeMishears) + (cfg.wakeAliases ?? []))
    var seen: [String] = []
    for w in cfg.wakeWords where !hidden.contains(w) && !seen.contains(w) { seen.append(w) }
    return seen
}

/// Wipes what Clarvis remembers: conversation history, long-term memory, the resumable session.
func clearMemory() {
    try? FileManager.default.removeItem(atPath: historyPath)
    try? "# What Clarvis remembers about \(loadConfig().userName ?? "the user")\n".write(toFile: memoryPath, atomically: true, encoding: .utf8)
    try? #"{"sessionId":"","lastAsk":0}"#.write(toFile: statePath, atomically: true, encoding: .utf8)
    log("memory cleared")
}

let notesHint = ""

let cancelWords: Set<String> = ["never mind", "nevermind", "cancel", "stop", "nothing", "no", "none", "forget it"]
let taskWords = ["research", "look up", "look into", "find out", "search", "compare", "summarize", "summarise",
                 "write", "make", "create", "organize", "plan", "draft", "fix", "set up", "figure out",
                 "take a note", "note that", "save", "remember", "download", "install", "build",
                 "click", "type", "press", "scroll", "fill", "go to", "select", "screen", "tap", "computer", "browse", "sign up", "book", "order", "agent", "agents", "deploy"]
let extraTaskWords: [String] = []

/// The open-source build has no text-to-speech: replies are captions only.
final class SpeechStream { func feed(_ t: String) {}; func finish(_ f: String) {} }

// MARK: - Listener

final class Listener: NSObject {
    enum State { case idle, awake, busy, off }
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))!
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var analyzer: AnyObject?   // AnalyzerSession on macOS 26+
    private var generation = 0
    private var silenceTimer: Timer?
    private var recycleTimer: Timer?
    private var command = ""
    private var lastLogged = ""
    private var lastError = ""
    private var levelLogTime = Date.distantPast
    // Loudness gate: background (TV, videos, people across the room) is quieter than someone talking to Clarvis.
    private var noiseFloor: Float = 0.01      // typical buffer peak when nobody is talking to it
    private var utterPeak: Float = 0          // loudest buffer since this transcript started
    private var simulated = false   // skip the loudness gate (sim, ⌥⇧Space)
    private var simText = false     // a simulated command: room audio must not overwrite it
    private var chainedFollowUps = 0
    let brain = ClaudeBrain()
    var onState: (State) -> Void = { _ in }
    private(set) var state = State.off { didSet { let s = state; DispatchQueue.main.async { self.onState(s) } } }

    func start() {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    log("Speech recognition not authorized (\(status.rawValue))")
                    self.alert("Clarvis needs Speech Recognition access. Enable it in System Settings → Privacy & Security → Speech Recognition, then relaunch.")
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async {
                        guard ok else {
                            self.alert("Clarvis needs Microphone access. Enable it in System Settings → Privacy & Security → Microphone, then relaunch.")
                            return
                        }
                        self.startEngine()
                    }
                }
            }
        }
    }

    private func alert(_ msg: String) {
        let a = NSAlert(); a.messageText = "Clarvis"; a.informativeText = msg; a.runModal()
    }

    private func startEngine() {
        pinInput(engine)
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        log("mic format: \(fmt.sampleRate) Hz, \(fmt.channelCount) ch")
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in
            guard let self else { return }
            if #available(macOS 26, *), let a = self.analyzer as? AnalyzerSession { a.append(buf) }
            else { self.request?.append(buf) }
            if let ch = buf.floatChannelData?[0] {
                var p: Float = 0
                for i in stride(from: 0, to: Int(buf.frameLength), by: 2) { p = max(p, abs(ch[i])) }
                self.utterPeak = max(self.utterPeak, p)
                // Floor follows quiet moments fast and loud ones very slowly.
                self.noiseFloor = p < self.noiseFloor ? self.noiseFloor * 0.9 + p * 0.1 : self.noiseFloor * 0.998 + p * 0.002
            }
            // Log mic level every 10 s so a silent/denied mic is visible in the log.
            if Date().timeIntervalSince(self.levelLogTime) > 10, let ch = buf.floatChannelData?[0] {
                self.levelLogTime = Date()
                var peak: Float = 0
                for i in 0..<Int(buf.frameLength) { peak = max(peak, abs(ch[i])) }
                log("mic peak: \(String(format: "%.4f", peak))")
            }
        }
        engine.prepare()
        do { try engine.start() } catch { log("audio engine failed: \(error)"); return }
        log("listening (on-device: \(recognizer.supportsOnDeviceRecognition))")
        beginTask()
    }

    func setEnabled(_ on: Bool) {
        if on, state == .off { beginTask() }
        if !on { endTask(); state = .off }
    }

    private func endTask() {
        generation += 1
        silenceTimer?.invalidate(); recycleTimer?.invalidate()
        request?.endAudio(); task?.cancel()
        request = nil; task = nil
        if #available(macOS 26, *) { (analyzer as? AnalyzerSession)?.cancel() }
        analyzer = nil
    }

    private var useAnalyzer: Bool {
        if #available(macOS 26, *) { return SpeechTranscriber.isAvailable } else { return false }
    }

    private var noWake = false
    private var idleReset: Timer?
    private var lastQuestion: String?
    private var wakeIndex = 0
    private var followUp: ((String) -> Void)?
    private var followUpPrompt: String?

    /// Ask a question and take the next thing said (no wake word) as the answer. Call from a worker thread.
    func ask(_ prompt: String, then: @escaping (String) -> Void) {
        followUp = then
        followUpPrompt = prompt
        speak(prompt, hold: true)
    }

    private func armSilence(_ wait: Double) {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in self?.finish() }
    }

    private func beginTask(noWake: Bool = false) {
        startRecognition()
        self.noWake = noWake
        if noWake { state = .awake; command = ""; armSilence(6) }
    }

    private func startRecognition() {
        utterPeak = 0
        endTask()
        let gen = generation
        if #available(macOS 26, *), useAnalyzer {
            command = ""
            state = .idle
            analyzer = AnalyzerSession(
                hints: ["Claude", "Hey Claude", "Claude Code", "Canvas", "Haiku", "Sonnet", "Opus", "Fable", "effort"] + callWords(loadConfig()).map { $0.capitalized } + loadShortcuts().flatMap(\.phrases),
                onText: { [weak self] t in
                    guard let self, gen == self.generation else { return }
                    self.heard(t)
                },
                onError: { [weak self] e in
                    guard let self, gen == self.generation else { return }
                    log("analyzer error: \(e.localizedDescription)")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        if gen == self.generation, self.state != .busy, self.state != .off { self.beginTask() }
                    }
                })
            recycleTimer = Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { [weak self] _ in
                guard let self, gen == self.generation, self.state == .idle else { return }
                self.beginTask()
            }
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.contextualStrings = ["Claude", "Canvas"] + loadShortcuts().flatMap(\.phrases)
        request = req
        command = ""
        state = .idle
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, gen == self.generation else { return }
                if let result {
                    let t = result.bestTranscription.formattedString
                    self.heard(t)
                }
                var retry = 0.3
                if let error {
                    let msg = error.localizedDescription
                    if msg != self.lastError { log("recognizer error: \(msg)"); self.lastError = msg }
                    retry = msg.contains("disabled") ? 5 : 1   // Dictation off: poll slowly
                } else if result != nil { self.lastError = "" }
                if error != nil || (result?.isFinal ?? false) {
                    if self.state == .awake, !self.command.isEmpty { self.finish() }
                    else if self.state != .busy && self.state != .off {
                        DispatchQueue.main.asyncAfter(deadline: .now() + retry) {
                            if gen == self.generation { self.beginTask() }
                        }
                    }
                }
            }
        }
        // Recognition tasks degrade after ~1 min; recycle while idle.
        recycleTimer = Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { [weak self] _ in
            guard let self, gen == self.generation, self.state == .idle else { return }
            self.beginTask()
        }
    }

    private func heard(_ transcript: String) {
        guard state == .idle || state == .awake, !simText else { return }
        if loadConfig().debug == true, transcript != lastLogged { log("hear: \(transcript)"); lastLogged = transcript }
        let words = fixClaude(normalize(transcript).split(separator: " ").map(String.init))
        if noWake {
            command = words.joined(separator: " ")
        } else {
            let wake = Set(loadConfig().wakeWords.map { $0.lowercased() } + ["claude"])
            // Lock onto the wake word that woke us, so "Claude, open Claude Code" keeps "Claude Code".
            if state == .idle {
                // The wake word must START what you say ("Claude, …" / "Hey Claude, …"). After each pause the
                // transcript is reset, so "claude" mid-sentence in someone else's conversation never wakes it.
                idleReset?.invalidate()
                idleReset = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
                    guard let self, self.state == .idle else { return }
                    self.beginTask()
                }
                let lead: Set<String> = ["hey", "ok", "okay", "yo", "hi", "um", "uh", "so"]
                var first = 0
                while first < words.count - 1, lead.contains(words[first]) { first += 1 }
                // Call words can be several words ("big c"); compare with spaces removed so
                // "big see" style splits like "a i" / "a.i." match too.
                let phrases = Set((loadConfig().wakeWords + (loadConfig().wakeAliases ?? []) + defaultAliases).map { normalize($0).replacingOccurrences(of: " ", with: "") } + ["claude"])
                var matchEnd: Int?
                var joined = ""
                for k in first..<min(words.count, first + 4) {
                    joined += words[k]
                    if phrases.contains(joined) { matchEnd = k }
                }
                guard let idx = matchEnd else { return }
                idleReset?.invalidate()
                wakeIndex = idx
                state = .awake
            }
            let idx = min(wakeIndex, words.count - 1)
            command = words.count > idx + 1 ? words[(idx + 1)...].joined(separator: " ") : ""
        }
        Caption.shared.listening(command, prompt: noWake ? followUpPrompt : nil)
        armSilence(command.isEmpty ? (noWake ? 6 : 5) : loadConfig().silenceSeconds)
    }

    /// ⌥⇧Space: start listening right now, no call word (and no background-noise filter).
    func listenNow() {
        guard state != .busy, state != .off else { return }
        beginTask(noWake: true)
        simulated = true
        command = ""
        Caption.shared.listening("", prompt: nil)
        armSilence(7)
    }

    /// ⌥⇧X: stop the current request, the voice, and any pending follow-up.
    func stopCurrent() {
        requestCancelled = true
        activeClaude?.terminate()
        followUp = nil; followUpPrompt = nil
        Caption.shared.hide()
        log("stopped by hotkey")
        if state != .busy { beginTask() }
    }

    /// ⌘⇧N snip: Claude looks at the selected region and helps without a voice command.
    func snip(_ path: String) {
        guard state != .busy else { Caption.shared.say("Still working on the last one."); return }
        endTask()
        state = .busy
        followUp = nil; followUpPrompt = nil
        chainedFollowUps = 0
        log("snip: \(path)")
        Caption.shared.thinking("screen snip", tag: "LOOKING")
        DispatchQueue.global().async {
            self.converse(snipPrompt(path), task: true, model: nil, effort: nil, computer: nil)
            DispatchQueue.main.async { self.beginTask(noWake: self.followUp != nil) }
        }
    }

    /// Runs `text` as if it had been heard (clarvis sim "…"; follow-up answers too).
    func simulate(_ text: String) {
        if text.hasPrefix("__snip ") { snip(String(text.dropFirst(7))); return }   // test hook for the ⌘⇧N path
        if state == .idle { state = .awake; noWake = true }
        simulated = true; simText = true
        command = normalize(text)
        Caption.shared.listening(command, prompt: followUp != nil ? followUpPrompt : nil)
        armSilence(0.6)
    }

    private func finish() {
        guard state == .awake else { return }
        let cmd = command
        simText = false
        endTask()
        guard !cmd.isEmpty else {
            simulated = false
            followUp = nil; followUpPrompt = nil
            Caption.shared.hide()
            beginTask(); return
        }
        // Too quiet compared with the room = background noise, not someone talking to Clarvis.
        let gate = max(Float(loadConfig().voiceGate ?? 0.05), noiseFloor * 4)
        if !simulated, utterPeak < gate {
            log("ignored (background): \(cmd)  [peak \(String(format: "%.3f", utterPeak)) < \(String(format: "%.3f", gate))]")
            followUp = nil; followUpPrompt = nil
            Caption.shared.hide()
            beginTask(); return
        }
        log("heard: \(cmd)  [peak \(String(format: "%.3f", utterPeak)), floor \(String(format: "%.3f", noiseFloor))]")
        simulated = false
        state = .busy
        let reply = followUp
        chainedFollowUps = reply == nil ? 0 : chainedFollowUps + 1
        followUp = nil; followUpPrompt = nil
        Caption.shared.thinking(cmd, tag: reply == nil && isTask(cmd) ? "WORKING" : "THINKING")
        DispatchQueue.global().async {
            if let reply { reply(cmd) } else { self.handle(cmd) }
            DispatchQueue.main.async { self.beginTask(noWake: self.followUp != nil) }
        }
    }

    func isTask(_ cmd: String) -> Bool {
        let c = " " + stripFillers(normalize(cmd)) + " "
        return (taskWords + extraTaskWords).contains { c.contains(" " + $0 + " ") }
    }

    func handle(_ cmd: String) {
        let c = stripFillers(normalize(cmd))
        if cancelWords.contains(c) { DispatchQueue.main.async { Caption.shared.hide() }; return }


        // Hide / show captions
        if c.split(separator: " ").count <= 5, c.contains("chat") || c.contains("captions") || c.contains("subtitles") {
            if ["hide", "close", "turn off"].contains(where: c.contains) { DispatchQueue.main.async { Caption.shared.setHidden(true) }; return }
            if ["show", "open", "turn on", "bring back"].contains(where: c.contains) { DispatchQueue.main.async { Caption.shared.setHidden(false) }; speak("Back."); return }
        }
        // Claude's computer viewer
        let showWords = ["show", "open", "let me see", "view", "watch", "see"]
        if c.contains("computer") || c.contains("browser") || c.contains("screen"),
           c.contains("your") || c.contains("claude"), c.split(separator: " ").count <= 8 {
            if ["hide", "close"].contains(where: c.contains) {
                DispatchQueue.main.async { ComputerViewer.shared.hide() }; speak("Hidden."); return
            }
            if showWords.contains(where: c.contains) {
                DispatchQueue.main.async { ComputerViewer.shared.show() }; speak("Here's my computer."); return
            }
        }

        if let s = matchShortcut(cmd, loadShortcuts()) {
            log("shortcut: \(s.phrases.first ?? "?")")
            speak(runShortcut(s) ?? "Done.")
            return
        }
        if settings(c) { return }
        var withPhoto = cmd
        // One-off override: "… with opus", "… using sonnet on high effort"
        var text = withClipboard(withPhoto, c)
        var model: String? = nil, effort: String? = nil
        let n = normalize(cmd)
        if let m = modelNames.first(where: { k, _ in n.contains("with " + k) || n.contains("using " + k) || n.hasPrefix("ask " + k) }) {
            model = m.value
        }
        effort = findEffort(n, suffix: " effort")
        let computer = pickComputer(n)
        converse(text, task: isTask(cmd), model: model, effort: effort, computer: computer)
    }

    /// Asks Claude with live captions. A reply that's a question keeps listening for the answer
    /// (no wake word) and continues the same conversation.
    func converse(_ text: String, task: Bool, model: String?, effort: String?, computer: String? = nil) {
        requestCancelled = false
        let started = Date()
        let voice = SpeechStream()
        let reply = brain.ask(text, task: task, model: model, effort: effort, computer: computer) { t in
            voice.feed(t)
            DispatchQueue.main.async { Caption.shared.stream(t) }
        }
        if requestCancelled { return }   // ⌥⇧X: stopped, say nothing
        Recent.shared.add(plainQuestion(text), reply)
        let after = loadConfig().notifyAfter ?? 20
        if after > 0, Date().timeIntervalSince(started) > after { Notify.done(plainQuestion(text), reply) }
        // Same question twice in a row = stuck: stop listening instead of looping.
        // Offers ("Anything else…?", "Want me to…?") aren't real questions: don't listen to the room for them.
        let lastSentence = reply.split(whereSeparator: { ".!".contains($0) }).last.map { normalize(String($0)) } ?? ""
        let offer = ["anything else", "want me to", "would you like", "should i", "do you want me", "need anything",
                     "let me know", "can i help", "shall i", "anything i can"].contains(where: lastSentence.contains)
        let confused = ["didn t catch", "didn't catch", "not sure what you", "didn't understand", "could you repeat"]
            .contains(where: reply.lowercased().contains)
        let question = reply.hasSuffix("?") && reply != lastQuestion && !offer && !confused && chainedFollowUps < 2
        lastQuestion = question ? reply : nil
        DispatchQueue.main.async { Caption.shared.streamDone(reply, hold: question) }
        voice.finish(reply)   // says the rest, then waits so the mic doesn't hear Clarvis talking
        if question {
            followUpPrompt = reply
            followUp = { [weak self] answer in
                if cancelWords.contains(stripFillers(normalize(answer))) {
                    DispatchQueue.main.async { Caption.shared.hide() }; return
                }
                self?.converse(answer, task: task, model: model, effort: effort, computer: pickComputer(normalize(answer)) ?? computer)
            }
        }
    }

    /// Voice settings: model, effort, text size. Returns true if handled.
    func settings(_ c: String) -> Bool {
        var cfg = loadConfig()
        let wc = c.split(separator: " ").count
        // Repeat / copy the last answer (no request needed)
        if wc <= 6, ["repeat that", "say that again", "what did you say", "repeat the answer", "repeat yourself", "come again"].contains(where: c.contains) {
            speak(Recent.shared.last?.answer ?? "Nothing to repeat yet."); return true
        }
        if wc <= 6, ["copy that", "copy the answer", "copy your answer", "copy it", "copy what you said", "copy the last answer"].contains(where: c.contains) {
            if let a = Recent.shared.last?.answer { copyToClipboard(a); speak("Copied.") } else { speak("Nothing to copy yet.") }
            return true
        }
        if wc <= 7, c.contains("start at login") || c.contains("start when i log in") || c.contains("open at login") {
            let on = !(c.contains("don t") || c.contains("dont") || c.contains("stop") || c.contains(" off") || c.contains("not "))
            LoginItem.set(on)
            speak(LoginItem.enabled == on ? (on ? "I'll start when you log in." : "I won't start at login.") : "macOS didn't allow that. Try Settings, Start at login.")
            return true
        }
        if wc <= 5, ["pause listening", "stop listening", "go to sleep", "mute yourself"].contains(where: c.contains) {
            speak("Paused. Press Option Shift P to wake me.")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.setEnabled(false) }
            return true
        }
        let words = Set(c.split(separator: " ").map(String.init))
        let scopeQ = words.contains("questions") || words.contains("question")
        let scopeT = words.contains("tasks") || words.contains("task") || words.contains("research")

        // Text size
        if words.count <= 9, c.contains("text") || c.contains("captions") || c.contains("font") {
            let cur = cfg.captionSize ?? 30
            var size: Double?
            if c.contains("smaller") || c.contains("small") { size = cur - 4 }
            if c.contains("bigger") || c.contains("larger") || c.contains("big") { size = cur + 4 }
            if c.contains("normal") || c.contains("default") || c.contains("reset") { size = 30 }
            if let num = c.split(separator: " ").compactMap({ Double($0) }).first, c.contains("size") { size = num }
            if let s = size {
                cfg.captionSize = min(64, max(14, s)); saveConfig(cfg)
                speak("Text size \(Int(cfg.captionSize!))."); return true
            }
        }

        let short = words.count <= 8
        let isSet = short && ["use ", "switch to ", "change to ", "set ", "change ", "go "].contains { c.hasPrefix($0) } || c.hasPrefix("model ")
        // Model
        if isSet, let m = modelNames.first(where: { k, _ in words.contains(k) }) {
            if !scopeT { cfg.model = m.value }
            if !scopeQ { cfg.taskModel = m.value }
            saveConfig(cfg)
            let scope = scopeQ ? " for questions" : scopeT ? " for tasks" : ""
            speak("Using \(m.value.capitalized)\(scope)."); return true
        }
        // Effort
        if short, c.contains("effort"), let e = findEffort(c) {
            if !scopeT { cfg.effort = e == "default" ? nil : e }
            if !scopeQ { cfg.taskEffort = e == "default" ? nil : e }
            saveConfig(cfg)
            speak(e == "default" ? "Effort back to default." : "Effort set to \(e)."); return true
        }
        if short, ["forget everything", "clear your memory", "wipe your memory", "delete your memory", "clear your history",
                    "delete your chat history", "reset your memory"].contains(where: c.contains) {
            clearMemory(); brain.sessionId = nil
            DispatchQueue.main.async { ChatCaption.shared.clear() }
            speak("Memory wiped. Fresh start."); return true
        }
        // Screen edge glow: "turn off the glow", "outline on"
        if wc <= 7, ["glow", "outline", "border"].contains(where: c.contains) {
            let off = ["off", "disable", "hide", "remove", "get rid", "no "].contains(where: c.contains)
            let on = !off && ["on", "enable", "show", "bring back"].contains(where: { c.contains($0) })
            if off || on {
                cfg.glow = on; saveConfig(cfg)
                if off { DispatchQueue.main.async { Glow.shared.set(.off) } }
                speak(on ? "Glow on." : "Glow off."); return true
            }
        }
        // Caption style
        for (k, v) in [("chat", "chat"), ("snapchat", "chat"), ("mini", "mini"), ("tiny", "mini"), ("small", "mini"),
                       ("classic", "classic"), ("normal", "classic"), ("big", "classic")]
        where short && c.contains(k) && (c.contains("style") || c.contains("mode") || c.contains("captions") || c.contains("ui")) {
            cfg.captionStyle = v; saveConfig(cfg)
            DispatchQueue.main.sync { Caption.shared.applyStyle() }
            speak("\(v.capitalized) style."); return true
        }
        // Text color: "make the text blue"
        if short, c.contains("text") || c.contains("color") || c.contains("colour"),
           let col = namedColors.keys.first(where: { words.contains($0) }) {
            cfg.captionColor = col; saveConfig(cfg)
            DispatchQueue.main.async { if loadConfig().captionStyle == "mini" { MiniCaption.shared.show() } }
            speak("Text is \(col) now."); return true
        }
        if short, ["open call words", "edit call words", "show call words", "call words window"].contains(where: c.contains) {
            DispatchQueue.main.async { CallWordsWindow.shared.show() }; return true
        }
        // Call words: "add call word jarvis", "remove wake word jarvis", "what are my call words"
        if c.contains("call word") || c.contains("wake word") || c.contains("callword") || c.contains("wakeword") {
            let ws = c.split(separator: " ").map(String.init)
            let skip: Set<String> = ["add", "new", "a", "the", "call", "wake", "word", "words", "callword", "wakeword", "remove",
                                     "delete", "as", "my", "make", "another", "set", "to", "be", "please"]
            // Everything after "call word(s)" is the phrase: "add call word hey jarvis" → "hey jarvis".
            var word: String?
            if let k = ws.lastIndex(where: { ["word", "words", "callword", "wakeword"].contains($0) }) {
                let rest = ws[(k + 1)...].drop(while: { ["as", "to", "be", "is"].contains($0) })
                if !rest.isEmpty { word = rest.joined(separator: " ") }
            }
            if word == nil { word = ws.last(where: { !skip.contains($0) && $0.count >= 3 }) }
            if c.contains("remove") || c.contains("delete"), let w = word {
                cfg.wakeWords.removeAll { $0 == w }; saveConfig(cfg)
                speak("Removed \(w.capitalized)."); return true
            }
            if c.contains("add") || c.contains("new") || c.contains("make") || c.contains("set"), let w = word {
                if !cfg.wakeWords.contains(w) { cfg.wakeWords.append(w) }; saveConfig(cfg)
                speak("Okay, I'll also answer to \(w.capitalized)."); return true
            }
            speak("Your call words are " + callWords(cfg).map { $0.capitalized }.joined(separator: ", ") + "."); return true
        }
        // Default computer: "use your computer by default", "default to my computer"
        if short, c.contains("computer") || c.contains("screen"), c.contains("default") || isSet,
           let comp = pickComputer(c) {
            cfg.computer = comp; saveConfig(cfg)
            speak(comp == "mine" ? "I'll use your computer by default." : "I'll use my own computer by default."); return true
        }
        if c.contains("which computer") || c.contains("what computer") {
            speak((cfg.computer ?? "claude") == "mine" ? "I use your computer by default." : "I use my own computer by default."); return true
        }
        // Status
        if c.contains("which model") || c.contains("what model") || c.contains("what effort") || c.contains("which effort") || c == "settings" {
            speak("Questions use \(cfg.model.capitalized) at \(cfg.effort ?? "default") effort, tasks use \((cfg.taskModel ?? "sonnet").capitalized) at \(cfg.taskEffort ?? cfg.effort ?? "default") effort.")
            return true
        }
        return false
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let listener = Listener()
    let settingsMenu = NSMenu()
    let recentMenu = NSMenu()
    @objc func copyRecent(_ m: NSMenuItem) {
        if let a = m.representedObject as? String { copyToClipboard(a); Caption.shared.say("Copied.") }
    }

    /// Rebuilt each time it opens so checkmarks match config.json.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === recentMenu {
            menu.removeAllItems()
            let items = Recent.shared.all
            if items.isEmpty { menu.addItem(withTitle: "Nothing yet", action: nil, keyEquivalent: "") }
            let tf = DateFormatter(); tf.timeStyle = .short
            for e in items {
                let m = NSMenuItem(title: "\(tf.string(from: e.time))  \(e.question.prefix(50))", action: #selector(copyRecent(_:)), keyEquivalent: "")
                m.toolTip = e.answer
                m.representedObject = e.answer
                m.target = self
                menu.addItem(m)
            }
            if !items.isEmpty {
                menu.addItem(.separator())
                let hint = NSMenuItem(title: "Click one to copy its answer", action: nil, keyEquivalent: ""); hint.isEnabled = false
                menu.addItem(hint)
            }
            return
        }
        guard menu === settingsMenu else { return }
        menu.removeAllItems()
        let cfg = loadConfig()
        func group(_ title: String, _ options: [(String, String)], current: String, key: String) {
            let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for (label, value) in options {
                let m = NSMenuItem(title: label, action: #selector(setOption(_:)), keyEquivalent: "")
                m.target = self; m.representedObject = [key, value]; m.state = value == current ? .on : .off
                sub.addItem(m)
            }
            it.submenu = sub; menu.addItem(it)
        }
        group("Caption style", [("Classic: big centered text", "classic"), ("Chat: Me / Claude on the left", "chat"),
                                ("Mini: teeny text, drag anywhere", "mini")], current: cfg.captionStyle ?? "classic", key: "captionStyle")
        group("Text color", ["white", "orange", "blue", "green", "red", "pink", "purple", "yellow", "cyan", "gray"].map { ($0.capitalized, $0) },
              current: cfg.captionColor ?? "white", key: "captionColor")
        group("Text size", [("Small", "20"), ("Medium", "30"), ("Large", "40")], current: String(Int(cfg.captionSize ?? 30)), key: "captionSize")
        group("Model for questions", ["haiku", "sonnet", "opus", "fable"].map { ($0.capitalized, $0) }, current: cfg.model, key: "model")
        group("Model for tasks", ["haiku", "sonnet", "opus", "fable"].map { ($0.capitalized, $0) }, current: cfg.taskModel ?? "sonnet", key: "taskModel")
        group("Default computer", [("Claude’s computer", "claude"), ("My computer", "mine")], current: cfg.computer ?? "claude", key: "computer")
        group("Notify when a long task finishes", [("On (after 20s)", "20"), ("Off", "0")],
              current: (cfg.notifyAfter ?? 20) > 0 ? "20" : "0", key: "notifyAfter")
        group("Screen edge glow", [("On", "on"), ("Off", "off")], current: cfg.glow == false ? "off" : "on", key: "glow")
        group("Start at login", [("On", "on"), ("Off", "off")], current: LoginItem.enabled ? "on" : "off", key: "login")
        menu.addItem(.separator())
        let cw = NSMenuItem(title: "Call words…", action: #selector(editCallWords), keyEquivalent: "")
        cw.target = self; menu.addItem(cw)
    }

    @objc func setOption(_ m: NSMenuItem) {
        guard let kv = m.representedObject as? [String], kv.count == 2 else { return }
        var cfg = loadConfig()
        switch kv[0] {
        case "captionStyle": cfg.captionStyle = kv[1]
        case "captionColor": cfg.captionColor = kv[1]
        case "captionSize": cfg.captionSize = Double(kv[1])
        case "model": cfg.model = kv[1]
        case "taskModel": cfg.taskModel = kv[1]
        case "computer": cfg.computer = kv[1]
        case "notifyAfter": cfg.notifyAfter = Double(kv[1])
        case "login": LoginItem.set(kv[1] == "on")
        case "glow": cfg.glow = kv[1] == "on"
        default: break
        }
        saveConfig(cfg)
        if kv[0] == "captionStyle" { Caption.shared.applyStyle() }
        if kv[0].hasPrefix("caption") { Caption.shared.say("This is how captions look now.") }
    }

    @objc func editCallWords() { CallWordsWindow.shared.show() }
    var item: NSStatusItem!
    var toggle: NSMenuItem!

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        toggle = NSMenuItem(title: "Pause listening", action: #selector(toggleListening), keyEquivalent: "")
        menu.addItem(toggle)
        menu.addItem(NSMenuItem(title: "Claude’s computer", action: #selector(openComputer), keyEquivalent: ""))
        let snipItem = NSMenuItem(title: "Ask about a screen area", action: #selector(startSnip), keyEquivalent: "n")
        snipItem.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(snipItem)
        let talkItem = NSMenuItem(title: "Talk now (no call word)", action: #selector(talkNow), keyEquivalent: " ")
        talkItem.keyEquivalentModifierMask = [.option, .shift]
        menu.addItem(talkItem)
        let pauseItem = NSMenuItem(title: "Pause / resume listening", action: #selector(toggleListening), keyEquivalent: "p")
        pauseItem.keyEquivalentModifierMask = [.option, .shift]
        menu.addItem(pauseItem)
        let recent = NSMenuItem(title: "Recent answers", action: nil, keyEquivalent: "")
        recentMenu.delegate = self
        recent.submenu = recentMenu
        menu.addItem(recent)
        let stopItem = NSMenuItem(title: "Stop Claude", action: #selector(stopClaude), keyEquivalent: "x")
        stopItem.keyEquivalentModifierMask = [.option, .shift]
        menu.addItem(stopItem)
        let hideItem = NSMenuItem(title: "Hide / show captions", action: #selector(toggleCaptions), keyEquivalent: "h")
        hideItem.keyEquivalentModifierMask = [.option, .shift]
        menu.addItem(hideItem)
        let settings = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        settingsMenu.delegate = self
        settings.submenu = settingsMenu
        menu.addItem(settings)
        menu.addItem(NSMenuItem(title: "Call words…", action: #selector(editCallWords), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Clear Claude’s memory…", action: #selector(confirmClearMemory), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Edit shortcuts…", action: #selector(editShortcuts), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Open log", action: #selector(openLog), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Clarvis", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for m in menu.items { m.target = m.action == #selector(NSApplication.terminate(_:)) ? nil : self }
        item.menu = menu
        listener.onState = { [weak self] s in self?.show(s) }
        show(.off)
        listener.start()
        Caption.shared.applyStyle()
        SnipHotKey.shared.onPress = { [weak self] in self?.startSnip() }
        SnipHotKey.shared.onToggleCaptions = { Caption.shared.toggleHidden() }
        SnipHotKey.shared.onStop = { [weak self] in self?.listener.stopCurrent() }
        SnipHotKey.shared.onListen = { [weak self] in self?.listener.listenNow() }
        SnipHotKey.shared.onPause = { [weak self] in
            guard let self else { return }
            let resume = self.listener.state == .off
            self.listener.setEnabled(resume)
            Caption.shared.say(resume ? "Listening." : "Paused. Option Shift P to resume.")
        }
        Notify.requestPermission()
        SnipHotKey.shared.register()
        _ = handsReady(prompt: true)   // ask once for Accessibility + Screen Recording (screen control)
        DistributedNotificationCenter.default().addObserver(forName: .init(appID + ".sim"), object: nil, queue: .main) { [weak self] n in
            if let t = n.object as? String { self?.listener.simulate(t) }
        }
    }

    func show(_ s: Listener.State) {
        let (sym, tip): (String, String) = switch s {
        case .idle: ("waveform", "Clarvis — say “Claude, …”")
        case .awake: ("waveform.circle.fill", "Clarvis — listening")
        case .busy: ("ellipsis.circle", "Clarvis — thinking")
        case .off: ("waveform.slash", "Clarvis — paused")
        }
        item.button?.image = NSImage(systemSymbolName: sym, accessibilityDescription: tip)
        item.button?.toolTip = tip
        toggle?.title = s == .off ? "Resume listening" : "Pause listening"
    }

    /// ⌘⇧N: drag a box, then Claude helps with what's in it.
    @objc func startSnip() {
        guard listener.state != .busy else { Caption.shared.say("Still working on the last one."); return }
        DispatchQueue.global().async {
            guard let path = captureRegion() else { return }   // Esc = cancelled
            DispatchQueue.main.async { self.listener.snip(path) }
        }
    }
    @objc func talkNow() { listener.listenNow() }
    @objc func stopClaude() { listener.stopCurrent() }
    @objc func toggleCaptions() { Caption.shared.toggleHidden() }
    @objc func toggleListening() { listener.setEnabled(listener.state == .off) }
    @objc func confirmClearMemory() {
        let a = NSAlert()
        a.messageText = "Clear Claude’s memory?"
        a.informativeText = "Deletes the conversation history, everything in its long-term memory, and the current conversation. It can’t be undone. Shortcuts are kept."
        a.addButton(withTitle: "Clear memory"); a.addButton(withTitle: "Cancel")
        a.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        clearMemory(); listener.brain.sessionId = nil; ChatCaption.shared.clear()
        Caption.shared.say("Memory wiped. Fresh start.")
    }
    @objc func openComputer() { ComputerViewer.shared.show() }
    @objc func editShortcuts() { _ = run("/usr/bin/open", ["-t", shortcutsPath]) }
    @objc func openLog() { _ = run("/usr/bin/open", ["-t", logPath]) }
}

// MARK: - CLI  (clarvis list | add | ask | run)

ensureFiles()
let argv = Array(CommandLine.arguments.dropFirst())
if let cmd = argv.first {
    if handsCommand(argv) { exit(0) }
    switch cmd {
    case "list":
        for s in loadShortcuts() { print("\(s.phrases.joined(separator: " / "))  →  \(s.action) \(s.url ?? s.app ?? s.command ?? "")\(s.profile.map { " [\($0)]" } ?? "")") }
    case "add":
        // clarvis add "open gmail" https://mail.google.com [chrome-profile]
        guard argv.count >= 3 else { print("usage: clarvis add \"<phrase>\" <url|app name> [chrome profile]"); exit(1) }
        let target = argv[2]
        var s: Shortcut
        if target.contains("://") {
            s = Shortcut(phrases: [argv[1]], action: argv.count > 3 ? "chrome" : "url", url: target,
                         profile: argv.count > 3 ? argv[3] : nil)
        } else {
            s = Shortcut(phrases: [argv[1]], action: "app", app: target)
        }
        var f = ShortcutFile(shortcuts: loadShortcuts()); f.shortcuts.append(s)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try! enc.encode(f).write(to: URL(fileURLWithPath: shortcutsPath))
        print("added: “\(argv[1])”")
    case "sim":
        DistributedNotificationCenter.default().postNotificationName(.init(appID + ".sim"),
            object: argv.dropFirst().joined(separator: " "), userInfo: nil, deliverImmediately: true)
    case "ask", "run":
        // Same path as a voice command, without the mic: clarvis ask "open canvas"
        let text = argv.dropFirst().joined(separator: " ")
        if let s = matchShortcut(text, loadShortcuts()) {
            print("shortcut → \(s.action)"); if let line = runShortcut(s) { print(line); if cmd == "run" { speak(line) } }
        } else {
            let reply = ClaudeBrain().ask(text); print(reply); if cmd == "run" { speak(reply) }
        }
    default:
        print("clarvis list | add \"<phrase>\" <url|app> [chrome profile] | ask \"<text>\" | run \"<text>\" (speaks)")
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
