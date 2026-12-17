#!/bin/zsh
# Builds Clarvis.app (ad-hoc signed), installs it to ~/Applications and links the `clarvis` CLI.
set -e
cd "${0:A:h}"
APP=build/Clarvis.app; ID=dev.clarvis.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
swiftc -O -o "$APP/Contents/MacOS/Clarvis" Sources/*.swift
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleName</key><string>Clarvis</string>
  <key>CFBundleExecutable</key><string>Clarvis</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Clarvis listens for “Claude, …” voice commands.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Clarvis transcribes your voice commands on-device.</string>
</dict></plist>
PLIST
# Pin the signature to the bundle id so macOS permissions survive rebuilds.
codesign --force --sign - --identifier $ID -r="designated => identifier \"$ID\"" "$APP"
mkdir -p ~/Applications ~/.local/bin
rm -rf ~/Applications/Clarvis.app && cp -R "$APP" ~/Applications/
ln -sf ~/Applications/Clarvis.app/Contents/MacOS/Clarvis ~/.local/bin/clarvis
echo "installed ~/Applications/Clarvis.app (CLI: clarvis). Open it, allow Microphone + Speech Recognition."
