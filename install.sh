#!/bin/bash
# Clarvis installer.
#   From the downloaded folder:   bash install.sh
#   One line (once it's on GitHub): curl -fsSL https://raw.githubusercontent.com/dylanatang12-cyber/clarvis/main/install.sh | CLARVIS_REPO=dylanatang12-cyber/clarvis bash
#   Remove it:                    bash install.sh --uninstall
set -e

bold() { printf "\n\033[1m%s\033[0m\n" "$*"; }
note() { printf "  %s\n" "$*"; }
ask()  {   # reads from the keyboard even under curl | bash; empty answer if there's no terminal
  local a=""
  if (exec </dev/tty) 2>/dev/null; then printf "  %s" "$1" >/dev/tty; read -r a </dev/tty || true; fi
  printf "%s" "$a"
}

APP="$HOME/Applications/Clarvis.app"
BIN="$HOME/.local/bin"

if [ "$1" = "--uninstall" ]; then
  bold "Removing Clarvis"
  pkill -f "$APP/Contents/MacOS/Clarvis" 2>/dev/null || true
  rm -rf "$APP" "$BIN/clarvis"
  note "Removed the app and the clarvis command."
  if [ "$(ask "Also delete its settings, memory and shortcuts in ~/.clarvis? [y/N] ")" = "y" ]; then
    rm -rf "$HOME/.clarvis"; note "Deleted ~/.clarvis."
  fi
  exit 0
fi

# Where are the files? (this folder, or download them when run with curl | bash)
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)"
if [ ! -d "$HERE/dist/Clarvis.app" ]; then
  if [ -z "$CLARVIS_REPO" ]; then
    echo "Run this from inside the Clarvis folder:  bash install.sh"; exit 1
  fi
  bold "Downloading Clarvis ($CLARVIS_REPO)"
  HERE="$(mktemp -d)"
  curl -fsSL "https://github.com/$CLARVIS_REPO/archive/refs/heads/main.tar.gz" | tar -xz -C "$HERE" --strip-components=1
fi

bold "1/6  Checking your Mac"
ver="$(sw_vers -productVersion)"; major="${ver%%.*}"
if [ "$major" -lt 14 ]; then echo "  Clarvis needs macOS 14 or newer (this Mac has $ver)."; exit 1; fi
note "macOS $ver ✓"
if [ "$major" -lt 26 ]; then
  note "On macOS $ver, speech recognition needs Dictation on: System Settings → Keyboard → Dictation."
fi

bold "2/6  Claude Code"
CLAUDE="$(command -v claude || true)"
[ -z "$CLAUDE" ] && [ -x "$BIN/claude" ] && CLAUDE="$BIN/claude"
if [ -z "$CLAUDE" ]; then
  note "Not installed yet. Installing it with Anthropic's official installer…"
  curl -fsSL https://claude.ai/install.sh | bash
  CLAUDE="$BIN/claude"; [ -x "$CLAUDE" ] || CLAUDE="$(command -v claude || true)"
fi
if [ -z "$CLAUDE" ] || [ ! -x "$CLAUDE" ]; then
  echo "  Couldn't find Claude Code. Install it from https://claude.com/claude-code and run this again."; exit 1
fi
note "Found at $CLAUDE ✓"

bold "3/6  Signing in to Claude"
if "$CLAUDE" auth status --json 2>/dev/null | grep -q '"loggedIn": *true'; then
  note "Already signed in ✓"
else
  note "A browser window will open. Sign in with your Claude account (Pro or Max)."
  "$CLAUDE" auth login </dev/tty
  "$CLAUDE" auth status --json 2>/dev/null | grep -q '"loggedIn": *true' || { echo "  Sign-in didn't finish. Run this installer again."; exit 1; }
  note "Signed in ✓"
fi

bold "4/6  Installing Clarvis"
mkdir -p "$HOME/Applications" "$BIN" "$HOME/.clarvis"
pkill -f "$APP/Contents/MacOS/Clarvis" 2>/dev/null || true
rm -rf "$APP"
cp -R "$HERE/dist/Clarvis.app" "$APP"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true     # it's not from the App Store
ln -sf "$APP/Contents/MacOS/Clarvis" "$BIN/clarvis"
"$BIN/clarvis" list >/dev/null 2>&1 || true                    # writes the default settings
CFG="$HOME/.clarvis/config.json"
plutil -replace claudePath -string "$CLAUDE" "$CFG" 2>/dev/null || true
NAME="$(ask "What should Claude call you? ")"
[ -n "$NAME" ] && plutil -replace userName -string "$NAME" "$CFG" 2>/dev/null || true
note "Installed to ~/Applications/Clarvis.app ✓"

bold "5/6  Extras"
if [ -z "$CLARVIS_TEST" ]; then
if command -v npm >/dev/null 2>&1 && [ -d "/Applications/Google Chrome.app" ]; then
  if [ "$(ask "Set up Claude's own background browser so it can browse without using your screen? [Y/n] ")" != "n" ]; then
    mkdir -p "$HOME/.clarvis/mcp"
    (cd "$HOME/.clarvis/mcp" && npm install --silent @playwright/mcp@0.0.84 >/dev/null 2>&1) && note "Claude's computer ready ✓" \
      || note "That didn't install. Claude can still use your screen."
  fi
else
  note "Skipping Claude's own browser (needs Google Chrome and Node.js). Claude can still use your screen."
fi
if [ "$(ask "Start Clarvis automatically when you log in? [Y/n] ")" != "n" ]; then
  osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"$APP\", hidden:true}" >/dev/null 2>&1 \
    && note "Starts at login ✓" || note "Couldn't add it. You can add it in System Settings → General → Login Items."
fi

fi

bold "6/6  Starting Clarvis"
[ -z "$CLARVIS_TEST" ] && open "$APP"
cat <<'DONE'

  Clarvis is running: look for the waveform icon in your menu bar.

  Allow these when macOS asks:
    • Microphone and Speech Recognition, so it can hear "Claude, …"
    • Screen Recording and Accessibility (System Settings → Privacy & Security)
      only if you want Claude to see and click on your screen

  Try:  "Claude, what's the weather like in Tokyo?"
        "Claude, open YouTube"
        "Claude, research the best cheap mechanical keyboards"

  Hotkeys:  ⌥⇧Space talk without the call word   ⌥⇧X stop
            ⌘⇧N  ask about part of the screen     ⌥⇧H hide/show captions

  Settings, call words and more live in the menu bar icon.
  To remove it:  bash install.sh --uninstall

DONE
