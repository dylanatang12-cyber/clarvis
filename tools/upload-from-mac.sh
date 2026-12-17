#!/bin/bash
# Uploads your local Clarvis-OSS folder to this GitHub repo.
# Run on your Mac:
#   curl -fsSL https://raw.githubusercontent.com/dylanatang12-cyber/clarvis/main/tools/upload-from-mac.sh | bash
# Or point it at a folder:
#   ... | bash -s -- /path/to/Clarvis-OSS

set -e
REPO="${CLARVIS_REPO:-dylanatang12-cyber/clarvis}"
REMOTE="${CLARVIS_REMOTE:-https://github.com/$REPO.git}"

if [ -t 1 ]; then B=$'\033[1m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; C=$'\033[36m'; N=$'\033[0m'; else B=""; G=""; Y=""; R=""; C=""; N=""; fi
TTY=/dev/tty; { : < "$TTY"; } 2>/dev/null || TTY=/dev/null
die() { printf "\n${R}${B}✖ %s${N}\n" "$1"; exit 1; }

# 1. git (on a fresh Mac this needs the Command Line Tools)
if [ "$(uname)" = "Darwin" ] && ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install 2>/dev/null || true
  die "Your Mac needs Apple's Command Line Tools first. A pop-up should have opened: click Install, wait for it to finish, then run this command again."
fi
command -v git >/dev/null || die "git isn't installed."

# 2. Find the Clarvis-OSS folder
SRC="$1"
if [ -z "$SRC" ]; then
  printf "${B}Looking for your Clarvis-OSS folder...${N}\n"
  SRC="$(find "$HOME" -maxdepth 5 -type d -name 'Clarvis-OSS' \
           -not -path '*/.Trash/*' -not -path '*/Library/*' -not -path '*/.git/*' 2>/dev/null \
         | while read -r d; do [ -f "$d/install.sh" ] && echo "$d"; done \
         | xargs -I{} stat -f '%m %N' {} 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2-)"
  # stat -f is macOS; fall back for other systems
  if [ -z "$SRC" ]; then
    SRC="$(find "$HOME" -maxdepth 5 -type d -name 'Clarvis-OSS' -not -path '*/.Trash/*' 2>/dev/null \
           | while read -r d; do [ -f "$d/install.sh" ] && echo "$d"; done | head -1)"
  fi
fi
if [ -z "$SRC" ] || [ ! -f "$SRC/install.sh" ]; then
  printf "${Y}Couldn't find it automatically.${N}\n"
  printf "Drag the Clarvis-OSS folder into this window, then press Enter: "
  read -r SRC < "$TTY"
  SRC="${SRC%/}"; SRC="${SRC//\\ / }"; SRC="${SRC#\'}"; SRC="${SRC%\'}"
fi
[ -f "$SRC/install.sh" ] || die "That folder doesn't have install.sh in it: $SRC"
printf "${G}Found:${N} %s\n" "$SRC"

# 3. Copy into a fresh checkout of the repo (your folder is not changed)
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
git clone -q -b main "$REMOTE" "$WORK/repo" 2>/dev/null || git clone -q "$REMOTE" "$WORK/repo" \
  || die "Couldn't download the repo from GitHub. Check your internet connection."
cd "$WORK/repo"

# Remove old copies of your files, but keep the ones that live only in the repo.
find . -mindepth 1 -maxdepth 1 ! -name .git ! -name setup.sh ! -name HOW-TO-INSTALL.md ! -name tools -exec rm -rf {} +
( cd "$SRC" && tar --exclude .git --exclude .DS_Store --exclude .build --exclude 'build' --exclude '*.zip' -cf - . ) | tar -xf -

# 4. Fill in the real repo name and point the README at the friendly installer
FILES="$(grep -rlI 'dylanatang12-cyber/clarvis' --exclude-dir=.git . || true)"
for f in $FILES; do
  sed -i.bak "s#dylanatang12-cyber/clarvis#$REPO#g" "$f" && rm -f "$f.bak"
done
NEWCMD="curl -fsSL https://raw.githubusercontent.com/$REPO/main/setup.sh | bash"
if [ -f README.md ] && ! grep -q 'HOW-TO-INSTALL.md' README.md; then
  { printf '> **New to this? Read [HOW-TO-INSTALL.md](HOW-TO-INSTALL.md).** Or open Terminal and paste:\n>\n> ```bash\n> %s\n> ```\n\n' "$NEWCMD"; cat README.md; } > README.new && mv README.new README.md
fi

# 5. Safety checks
BIG="$(find . -path ./.git -prune -o -type f -size +95M -print)"
[ -z "$BIG" ] || die "These files are too big for GitHub (over 100 MB): $BIG"
if [ -f "$SRC/export_oss.sh" ]; then
  printf "${Y}Tip:${N} if you changed Clarvis since the last export, run export_oss.sh first. It checks for personal info.\n"
fi

git add -A
if git diff --cached --quiet; then
  printf "\n${G}${B}✔ GitHub already has the latest version. Nothing to upload.${N}\n"; exit 0
fi
printf "\n${B}About to upload these changes:${N}\n"
git diff --cached --stat | tail -15
git -c user.name="${GIT_NAME:-Clarvis}" -c user.email="${GIT_EMAIL:-clarvis@users.noreply.github.com}" \
  commit -q -m "Update Clarvis-OSS"

# 6. Push
if [ -n "$CLARVIS_REMOTE" ]; then
  git push -q origin HEAD:main
else
  cat <<EOF

${B}GitHub needs a one-time key (a "token") to upload.${N}
  1. Open: ${C}https://github.com/settings/tokens/new?scopes=repo&description=Clarvis%20upload${N}
  2. Pick an expiration (7 days is fine), scroll down, click ${B}Generate token${N}
  3. Copy the token (starts with ghp_)
EOF
  [ "$(uname)" = "Darwin" ] && open "https://github.com/settings/tokens/new?scopes=repo&description=Clarvis%20upload" 2>/dev/null || true
  printf "\nPaste the token here and press Enter (it stays hidden): "
  read -rs TOKEN < "$TTY"; echo
  [ -n "$TOKEN" ] || die "No token entered."
  git push -q "https://x-access-token:${TOKEN}@github.com/$REPO.git" HEAD:main \
    || die "Upload failed. Check that the token has the 'repo' box ticked, then try again."
  unset TOKEN
fi

cat <<EOF

${G}${B}✔ Uploaded!${N}  https://github.com/$REPO

Send your friend this:
  1. Open Terminal (Command+Space, type Terminal, press Enter)
  2. Paste this and press Enter:

     ${C}$NEWCMD${N}

  Step-by-step guide: https://github.com/$REPO/blob/main/HOW-TO-INSTALL.md
EOF
