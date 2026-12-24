#!/bin/bash
# Builds and opens the tap test with Apple's Command Line Tools. Does not touch SoundMax.
set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(sw_vers -productVersion)
if [ "$(printf '14.4\n%s\n' "$VERSION" | sort -t. -k1,1n -k2,2n | head -1)" != "14.4" ]; then
  echo "This test needs macOS 14.4 or later. This Mac has $VERSION."
  exit 1
fi

APP="build/SoundMaxTapTest.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS"

xcrun swiftc -O -parse-as-library -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
      -target "$(uname -m)-apple-macos14.4" TapTest.swift -o "$APP/Contents/MacOS/SoundMaxTapTest"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>SoundMaxTapTest</string>
	<key>CFBundleIdentifier</key><string>com.yourname.SoundMaxTapTest</string>
	<key>CFBundleName</key><string>SoundMax Tap Test</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>0.1</string>
	<key>NSAudioCaptureUsageDescription</key>
	<string>The test captures your Mac's sound to check it can be equalised without BlackHole. Nothing is recorded or sent.</string>
	<key>NSMicrophoneUsageDescription</key>
	<string>Only needed if your output device also has a microphone. Nothing is recorded.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
open "$APP"
echo "==> Built and opened $APP"
