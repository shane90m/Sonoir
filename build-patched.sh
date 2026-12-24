#!/bin/bash
# Builds the patched SoundMax and installs it to /Applications.
# Works with full Xcode, or with just the Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="SoundMax"
BUNDLE_ID="com.yourname.SoundMax"   # same ID as the official build, so your presets and device profiles carry over

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Swift compiler not found. Run:  xcode-select --install   then run this script again."
  exit 1
fi

rm -rf build
if xcodebuild -version >/dev/null 2>&1; then
  echo "==> Full Xcode found, building with xcodebuild"
  command -v xcodegen >/dev/null || brew install xcodegen
  xcodegen generate
  xcodebuild -project SoundMax.xcodeproj -scheme SoundMax -configuration Release \
             -derivedDataPath build/dd CODE_SIGN_IDENTITY="-" build | tail -5
  APP="build/dd/Build/Products/Release/$APP_NAME.app"
else
  echo "==> Command Line Tools only, building with swiftc (no custom app icon)"
  SDK=$(xcrun --sdk macosx --show-sdk-path)
  APP="build/$APP_NAME.app"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  # shellcheck disable=SC2046
  xcrun swiftc -O -parse-as-library -sdk "$SDK" -target "$(uname -m)-apple-macos13.0" \
        $(find SoundMax -name '*.swift') -o "$APP/Contents/MacOS/$APP_NAME"
  sed -e 's/$(DEVELOPMENT_LANGUAGE)/en/' \
      -e "s/\$(EXECUTABLE_NAME)/$APP_NAME/" \
      -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/" \
      -e "s/\$(PRODUCT_NAME)/$APP_NAME/" \
      SoundMax/Info.plist > "$APP/Contents/Info.plist"
  codesign --force --sign - --entitlements SoundMax/SoundMax.entitlements "$APP"
fi

echo "==> Installing to /Applications"
osascript -e "quit app \"$APP_NAME\"" 2>/dev/null || true
pkill -x "$APP_NAME" 2>/dev/null || true
sleep 1
rm -rf "/Applications/$APP_NAME.app"
cp -R "$APP" "/Applications/$APP_NAME.app"
open "/Applications/$APP_NAME.app"
echo "==> Done. Open SoundMax from the menu bar, pick your LG output and press Start once."

