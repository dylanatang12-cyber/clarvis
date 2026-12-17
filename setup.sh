#!/bin/bash
# Clarvis friendly installer.
# Paste this into Terminal:
#   curl -fsSL https://raw.githubusercontent.com/dylanatang12-cyber/clarvis/main/setup.sh | bash
#
# It explains each step in plain English, then runs install.sh.

REPO="${CLARVIS_REPO:-dylanatang12-cyber/clarvis}"
RAW="https://raw.githubusercontent.com/$REPO/main"

if [ -t 1 ]; then
  B=$'\033[1m'; D=$'\033[2m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; C=$'\033[36m'; N=$'\033[0m'
else
  B=""; D=""; G=""; Y=""; R=""; C=""; N=""
fi

# Keyboard input comes from the terminal, not from the curl pipe.
TTY=/dev/tty
{ : < "$TTY"; } 2>/dev/null || TTY=/dev/null

pause() {
  printf "\n${C}%s${N} " "${1:-Press Enter to keep going (or Control+C to stop)...}"
  read -r _ < "$TTY"
}

line() { printf "${D}──────────────────────────────────────────────────────────${N}\n"; }

clear 2>/dev/null
cat <<EOF

${B}  👋  Welcome to the Clarvis installer${N}

  Clarvis is a voice assistant for your Mac. You say "Claude ..."
  and it answers, opens apps, and can look at your screen.

EOF
line
cat <<EOF
${B}  Before you start, you need:${N}

   ✅  A Mac (any Mac from the last few years)
   ✅  A paid Claude plan (Pro or Max) at claude.ai
   ✅  About 5 minutes

${B}  Here's what is going to happen:${N}

   1.  It installs "Claude Code" (the part that talks to Claude)
   2.  A web page opens. ${B}Sign in to your Claude account${N} there,
       then come back to this window
   3.  It installs the Clarvis app
   4.  Your Mac will pop up a few "Allow?" boxes.
       ${B}Click Allow / OK on all of them${N} (microphone, speech,
       screen recording, accessibility)

EOF
line
cat <<EOF
${B}  Good to know:${N}

   🔑  If it asks for a ${B}Password${N}, type the password you use to
       unlock your Mac. ${Y}Nothing shows up while you type. That's
       normal!${N} Just type it and press Enter.

   ❓  If it asks a question like "(y/n)", type ${B}y${N} and press Enter.

   🛑  You can stop at any time by pressing ${B}Control + C${N}.

   ⏳  Text scrolling by is fine. Don't close this window until
       you see "${G}All done${N}".
EOF

pause "Press Enter to start installing (or Control+C to quit)..."

printf "\n${B}Downloading the installer...${N}\n"
TMP="$(mktemp -t clarvis-install.XXXXXX 2>/dev/null || mktemp)"
if ! curl -fsSL "$RAW/install.sh" -o "$TMP"; then
  cat <<EOF

${R}${B}  ✖  Couldn't download the installer.${N}

  Check that you're connected to the internet and try again.
  If it still fails, take a screenshot of this window and send it
  to the person who gave you this.
EOF
  exit 1
fi

printf "${G}Got it. Starting now.${N}\n\n"
line
CLARVIS_REPO="$REPO" bash "$TMP" < "$TTY"
STATUS=$?
rm -f "$TMP"
line

if [ "$STATUS" -ne 0 ]; then
  cat <<EOF

${R}${B}  ✖  Something went wrong (error code $STATUS).${N}

  Don't worry, nothing is broken. Try this:
   • Scroll up and look for ${R}red${N} text or the word "error"
   • Take a screenshot of it and send it to the person who
     gave you this
   • You can run the same command again. It's safe to retry.
EOF
  exit "$STATUS"
fi

cat <<EOF

${G}${B}  🎉  All done! Clarvis is installed.${N}

${B}  Now try it:${N}

   1.  Look at the ${B}top-right of your screen${N} (the menu bar, by the
       clock). There's a new Clarvis icon there.
   2.  If your Mac shows "Allow?" pop-ups, click ${B}Allow${N}.
   3.  Say out loud: ${B}"Claude, what time is it?"${N}

${B}  Handy shortcuts:${N}

   ⌘ ⇧ N        Drag a box around something on screen to ask about it
   ⌥ ⇧ Space    Talk without saying "Claude" first
   ⌥ ⇧ H        Hide / show the text window
   ⌥ ⇧ X        Stop what Claude is doing
   (⌘ = Command   ⇧ = Shift   ⌥ = Option)

${B}  If it stops working:${N}

   • ${B}It doesn't answer:${N} your Claude sign-in probably expired.
     Open Terminal, type ${C}claude${N}, press Enter and sign in again.
     Then quit Clarvis from the menu bar and open it again.
   • ${B}It doesn't hear you:${N} open System Settings → Privacy &
     Security → Microphone and turn Clarvis on. Also check
     System Settings → Sound → Input is set to your Mac's mic.

  You can close this window now.

EOF
