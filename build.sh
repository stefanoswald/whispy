#!/bin/bash
set -e
cd "$(dirname "$0")"

APP_NAME="Whispy"
BUILD_DIR=".build/release"
APP_BUNDLE="$APP_NAME.app"
SIGNING_IDENTITY="Whispy Local Signing"

echo "Building $APP_NAME (release)..."
swift build -c release

echo "Assembling app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp Info.plist "$APP_BUNDLE/Contents/Info.plist"

# Stable signing identity keeps Accessibility/Input Monitoring grants across
# rebuilds. Ad-hoc signing (the fallback) changes the app's identity every
# build, which SILENTLY REVOKES those grants — paste stops working with no
# error. Reuses the WhisperPTT certificate if you already made one.
IDENTITIES=$(security find-identity -v -p codesigning 2>/dev/null)
USED_IDENTITY=""
for CANDIDATE in "$SIGNING_IDENTITY" "WhisperPTT Local Signing"; do
    if echo "$IDENTITIES" | grep -q "$CANDIDATE"; then
        USED_IDENTITY="$CANDIDATE"
        break
    fi
done

if [ -n "$USED_IDENTITY" ]; then
    echo "Signing with stable local identity: $USED_IDENTITY"
    codesign --force --deep --sign "$USED_IDENTITY" "$APP_BUNDLE"
else
    echo ""
    echo "⚠️  WARNING: no local signing certificate found — using ad-hoc signing."
    echo "⚠️  Accessibility permission WILL break on every rebuild (paste will"
    echo "⚠️  silently stop working). Create the one-time certificate described"
    echo "⚠️  in README.md ('Stable code signing') to fix this permanently."
    echo ""
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo ""
echo "Done. $APP_BUNDLE is ready."
echo "Move it to /Applications, launch it, and grant Microphone + Accessibility when prompted."
