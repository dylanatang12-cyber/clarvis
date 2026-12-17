> **New to this? Read [HOW-TO-INSTALL.md](HOW-TO-INSTALL.md).** Or open Terminal and paste:
>
> ```bash
> curl -fsSL https://raw.githubusercontent.com/dylanatang12-cyber/clarvis/main/setup.sh | bash
> ```

# Clarvis

A JARVIS-style voice assistant for macOS that runs on your Claude subscription. Say
"Claude, …" and it does it: answers questions, researches, runs tasks, opens apps and sites,
and can use your screen or its own background browser.

It drives the [Claude Code](https://claude.com/claude-code) CLI (`claude -p`), so requests use
your existing Claude login. Nothing else to sign up for.

## Features

- **Wake words**: "Claude, …" by default. Add your own (multi-word works) in Settings → Call words.
  The wake word has to start what you say, so it ignores "Claude" mid-conversation.
- **Captions**: no-background text in three styles: Classic (big, centered), Chat
  (Me / Claude on the left), Mini (tiny, recolorable, drag anywhere). Replies stream in live.
- **Shortcuts**: instant commands with no Claude call, in `~/.clarvis/shortcuts.json`
  (open a URL, a URL in a specific Chrome profile, an app, or run a shell command). Claude can
  add them for you by voice and asks if something is unclear.
- **Two computers**: Claude can use **your screen** (screenshots, clicks, typing, keys,
  scrolling) or **its own computer**, a headless Chrome in the background you can watch from
  the menu bar. It uses your default unless you say "on my computer" or "on your computer".
- **Memory**: a conversation log and a long-term memory file that survive restarts, plus a
  "Clear Claude's memory…" button.
- **Agents, models, effort**: Claude can deploy subagents. Pick the model or effort by voice
  ("use Opus", "set effort to high", "…with Sonnet") or in Settings.
- **Safety**: it never types passwords or payment details, asks before sending, posting, buying,
  submitting or deleting, and can't run `rm`, `sudo` or `git push`.

## Install (easy way)

1. Get the `Clarvis-OSS` folder (unzip it, or `git clone` the repo).
2. Open **Terminal** and run:

```bash
bash ~/Downloads/Clarvis-OSS/install.sh
```

(Use wherever you put the folder. You can also type `bash ` and drag `install.sh` into the Terminal window.)

The installer checks your Mac, installs [Claude Code](https://claude.com/claude-code) if you don't have it,
signs you in with your Claude account (Pro or Max) in the browser, installs the app, and starts it.
Allow **Microphone** and **Speech Recognition** when asked. For Claude to see and click your screen,
also allow **Screen Recording** and **Accessibility** in System Settings → Privacy & Security.

Once this is on GitHub, it's one line (replace `dylanatang12-cyber/clarvis`):

```bash
curl -fsSL https://raw.githubusercontent.com/dylanatang12-cyber/clarvis/main/install.sh | CLARVIS_REPO=dylanatang12-cyber/clarvis bash
```

To remove it: `bash install.sh --uninstall`.

**Needs:** macOS 14 or later (on macOS 14 and 15, turn on Dictation in System Settings → Keyboard;
macOS 26 doesn't need it) and a Claude Pro or Max subscription. Optional: Google Chrome and Node.js,
for Claude's own background browser (the installer offers to set it up).

## Build from source

Needs the Xcode command-line tools (`xcode-select --install`). Run `./build.sh`; it installs to
`~/Applications/Clarvis.app` and links the `clarvis` command.

## Use

| Say | Does |
|---|---|
| "Claude, what's the capital of Peru?" | asks Claude (fast model) |
| "Claude, research the best budget mics" | a task: stronger model, may use agents |
| "Claude, on my computer, click Submit" | controls your screen |
| "Claude, show your computer" | live view of Claude's background browser |
| "Claude, add a shortcut so 'open mail' opens Gmail" | edits shortcuts |
| "Claude, use Opus" / "set effort to high" | model / effort |
| "Claude, switch to chat style" / "make the text smaller" | captions |
| "Claude, forget everything" | clears memory |

Settings live in `~/.clarvis/config.json` (set `"userName"` so Claude knows what to call you).
The `clarvis` CLI: `clarvis list | add | ask "…" | sim "…"`, plus `screen | click | type | key | scroll`.

## License

AGPL-3.0. See `LICENSE` and `NOTICE`.
