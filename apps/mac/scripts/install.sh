#!/bin/bash
# Build ShuaCrew (Shua in the notch) and install it as /Applications/ShuaCrew.app.
#   SHUACREW_STAGE=/some/dir  build and sign into that folder only; don't touch the installed app.
# The app carries its brain (apps/brain + its node_modules) in Contents/Resources/brain and runs it with this
# Mac's Node, whose path is pinned at build time.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(cd ../.. && pwd)
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-beta.app/Contents/Developer}"
if [ ! -f Resources/AppIcon.icns ]; then
  ICON=$(mktemp -d)
  swift scripts/make-icon.swift "$ICON/icon.png"
  mkdir -p "$ICON/AppIcon.iconset"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$ICON/icon.png" --out "$ICON/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) "$ICON/icon.png" --out "$ICON/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICON/AppIcon.iconset" -o Resources/AppIcon.icns
fi
swift build -c release --product ShuaCrew
BIN=$(swift build -c release --show-bin-path)/ShuaCrew
STAGE_DIR="${SHUACREW_STAGE:-$(mktemp -d)}"
STAGE="$STAGE_DIR/ShuaCrew.app"
rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp "$BIN" "$STAGE/Contents/MacOS/ShuaCrew"
cp Resources/AppIcon.icns "$STAGE/Contents/Resources/"

# Shua's voice: the Kokoro worker script (its Python runtime and model live in ~/.shuacrew/speech/installed).
mkdir -p "$STAGE/Contents/Resources/speech"
cp "$ROOT/apps/speech/kokoro_worker.py" "$STAGE/Contents/Resources/speech/"
# Local eyes: the grounding worker (its runtime and model: apps/vision/setup.sh, ~/.shuacrew/vision + the HF cache).
mkdir -p "$STAGE/Contents/Resources/vision"
cp "$ROOT/apps/vision/vision_worker.py" "$ROOT/apps/vision/grounders.py" "$STAGE/Contents/Resources/vision/"

# The daily backup of ~/.shuacrew (run by the app: Backup.swift).
cp "$ROOT/apps/mac/scripts/backup.sh" "$STAGE/Contents/Resources/backup.sh"

# The brain: source plus a flat, self-contained node_modules (no links back into this checkout).
BRAIN="$STAGE/Contents/Resources/brain"
(cd "$ROOT" && pnpm --filter @shuacrew/brain deploy --prod --legacy --config.node-linker=hoisted "$BRAIN" >/dev/null)
# Shua runs the Claude Code you already have (~/.local/bin/claude), so the SDK's own copies aren't needed.
rm -rf "$BRAIN"/node_modules/@anthropic-ai/claude-agent-sdk-* "$BRAIN"/node_modules/.bin "$BRAIN"/node_modules/.pnpm 2>/dev/null || true
find "$BRAIN" -type l -delete
command -v node > "$BRAIN/.node-path"
node --version | \grep -qE '^v(2[5-9]|[3-9][0-9])\.' || { echo "Node 25+ is needed (it runs the brain's TypeScript directly)." >&2; exit 1; }

cat > "$STAGE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>ShuaCrew</string>
  <key>CFBundleDisplayName</key><string>ShuaCrew</string>
  <key>CFBundleIdentifier</key><string>dev.shuacrew.mac</string>
  <key>CFBundleExecutable</key><string>ShuaCrew</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>ShuaCrew link</string><key>CFBundleURLSchemes</key><array><string>shuacrew</string></array></dict></array>
  <key>NSAppleEventsUsageDescription</key><string>So Shua can drive your apps when you ask: play music, write in Notes, send mail you approve, change settings.</string>
  <key>NSAppleMusicUsageDescription</key><string>So Shua can show and play your Apple Music.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>So Shua can tell you what's next and plan around your meetings. Read on this Mac.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>So Shua can read and add reminders when you ask.</string>
  <key>NSContactsUsageDescription</key><string>So Shua knows who you mean ("email Sam"). Looked up on this Mac.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>So you can talk to Shua. Your voice is turned into words on this Mac.</string>
  <key>NSMicrophoneUsageDescription</key><string>So you can talk to Shua. Listening happens only while the notch shows it's listening.</string>
  <key>NSAudioCaptureUsageDescription</key><string>So the notch's bars can move with your music. Levels only, on this Mac.</string>
  <key>NSCameraUsageDescription</key><string>Only when you ask Shua to look through your camera.</string>
  <key>NSPhotoLibraryUsageDescription</key><string>So Shua can find and share your photos when you ask.</string>
  <key>NSDesktopFolderUsageDescription</key><string>So Shua can open and organise files on your Desktop when you ask.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>So Shua can open and organise your documents when you ask.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>So Shua can find and tidy what you download when you ask.</string>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Only so Shua can turn Bluetooth on or off, or connect your headphones, when you ask.</string>
  <key>NSLocationUsageDescription</key><string>Only when you ask Shua about weather, travel or places near you.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Only when you ask Shua about weather or places near you.</string>
  <key>NSScreenCaptureUsageDescription</key><string>So Shua can see your screen when you ask about it or ask it to do something there.</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
# Sign with your Apple Development identity: macOS privacy grants then belong to "ShuaCrew by you" and survive
# rebuilds. Ad-hoc signing has no Team ID, so Screen Recording would be forgotten after every quit.
if [ -z "${SHUACREW_SIGN_IDENTITY:-}" ]; then
  SHUACREW_SIGN_IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/^[[:space:]]*[0-9]*)[[:space:]]*\([A-F0-9]\{40\}\) "Apple Development:.*$/\1/p' | /usr/bin/head -1)
fi
if [ -z "${SHUACREW_SIGN_IDENTITY:-}" ]; then
  echo "No Apple Development identity. Refusing an ad-hoc build: Screen Recording would not stick." >&2
  exit 1
fi
echo "signing as: $SHUACREW_SIGN_IDENTITY"
codesign --force --sign "$SHUACREW_SIGN_IDENTITY" "$STAGE"
SIGN_INFO=$(codesign -dv "$STAGE" 2>&1)
echo "$SIGN_INFO" | \grep -q 'TeamIdentifier=not set' && { echo "Signing failed: no Team ID." >&2; exit 1; }
codesign --verify --strict "$STAGE"
if [ -n "${SHUACREW_STAGE:-}" ]; then echo "staged $STAGE"; exit 0; fi

# Install: quit the running copy (its brain quits with it), keep the old one as a backup, put the new one in place.
if pgrep -xq ShuaCrew; then
  osascript -e 'tell application id "dev.shuacrew.mac" to quit' >/dev/null 2>&1 || true
  for _ in $(seq 1 40); do pgrep -xq ShuaCrew || break; sleep 0.25; done
  pgrep -xq ShuaCrew && { echo "ShuaCrew didn't quit; quit it and run this again." >&2; exit 1; }
fi
INSTALL_STAGE=$(mktemp -d /Applications/.shuacrew-install.XXXXXX)
ditto "$STAGE" "$INSTALL_STAGE/ShuaCrew.app"
BACKUPS="$HOME/.shuacrew/app-backups"
mkdir -p "$BACKUPS"
BACKUP="$BACKUPS/ShuaCrew-$(date +%Y%m%d-%H%M%S).app"
if [ -d /Applications/ShuaCrew.app ]; then mv /Applications/ShuaCrew.app "$BACKUP"; echo "previous app kept at $BACKUP"; fi
if ! mv "$INSTALL_STAGE/ShuaCrew.app" /Applications/ShuaCrew.app; then
  [ ! -e /Applications/ShuaCrew.app ] && [ -d "$BACKUP" ] && mv "$BACKUP" /Applications/ShuaCrew.app
  exit 1
fi
rmdir "$INSTALL_STAGE"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for old in "$BACKUPS"/ShuaCrew-*.app; do [ -d "$old" ] && "$LSREGISTER" -u "$old" 2>/dev/null || true; done
"$LSREGISTER" -f /Applications/ShuaCrew.app 2>/dev/null || true
open /Applications/ShuaCrew.app
echo "installed and opened /Applications/ShuaCrew.app"
