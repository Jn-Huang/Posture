#!/bin/bash
# Builds build/Posture.app (release, signed). Usage: scripts/build-app.sh [--install]
# --install copies it to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Posture
BIN="$(swift build -c release --show-bin-path)/Posture"

APP="build/Posture.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Posture"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# macOS ties the camera permission to the app's signature. Signing every build with the same local
# certificate keeps the permission across rebuilds; with an ad-hoc signature macOS asks again after
# each build. Uses the local "EyeBreak Local Signing" certificate when it exists.
SIGNING_DIR="$HOME/Library/Application Support/EyeBreak Signing"
KC="$SIGNING_DIR/eyebreak-signing.keychain-db"
if [[ -f "$KC" && -f "$SIGNING_DIR/keychain-password" ]]; then
    security unlock-keychain -p "$(cat "$SIGNING_DIR/keychain-password")" "$KC"
    codesign --force --keychain "$KC" --sign "EyeBreak Local Signing" --timestamp=none "$APP"
    echo "Built $APP (signed: EyeBreak Local Signing)"
else
    codesign --force --sign - --timestamp=none "$APP"
    echo "Built $APP (ad-hoc signed: macOS will ask for the camera again after each rebuild)"
fi

if [[ "${1:-}" == "--install" ]]; then
    DEST="$HOME/Applications/Posture.app"
    pkill -x Posture 2>/dev/null || true
    rm -rf "$DEST"
    mkdir -p "$HOME/Applications"
    cp -R "$APP" "$DEST"
    echo "Installed $DEST"
fi
