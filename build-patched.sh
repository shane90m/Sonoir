#!/bin/bash
# Build only. No installation, running process or audio route changes.
set -euo pipefail
cd "$(dirname "$0")"
SDK=$(xcrun --sdk macosx --show-sdk-path)
ARCHS="arm64 x86_64"
APP="build/public/SoundMax.app"
FLAGS="-D PUBLIC_RELEASE"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BASE=$(dirname "$APP")
parts=()
for arch in $ARCHS; do
TARGET="$arch-apple-macos13.0"
parts+=("$BASE/program-$arch")
xcrun clang -std=gnu11 -Wall -Werror -O3 -target "$TARGET" -isysroot "$SDK" -c SoundMax/Audio/Render.c -o "$BASE/Render-$arch.o"
xcrun swiftc $FLAGS -module-cache-path build/cache -O -parse-as-library -sdk "$SDK" -target "$TARGET" -import-objc-header SoundMax/Audio/Render.h \
  SoundMax/Audio/AudioEngine.swift SoundMax/Audio/Headroom.swift SoundMax/Audio/MixPlan.swift SoundMax/Audio/NativeCapture.swift SoundMax/Audio/Recording.swift SoundMax/Audio/SpectrumAnalyzer.swift SoundMax/ContentView.swift SoundMax/Genre/AdaptiveEQ.swift SoundMax/Genre/Discogs.swift SoundMax/Genre/GenreCurves.swift SoundMax/Genre/GenreRouter.swift SoundMax/Genre/GenreViews.swift SoundMax/Genre/LocalPlayback.swift SoundMax/Genre/MusicTrack.swift SoundMax/Genre/SpotifyClient.swift SoundMax/Genre/TrackMemory.swift SoundMax/Models/AudioDeviceManager.swift SoundMax/Models/AutoEQManager.swift SoundMax/Models/DeviceProfile.swift SoundMax/Models/EQModel.swift SoundMax/Models/EQPreset.swift SoundMax/Models/LaunchAtLogin.swift SoundMax/Models/VolumeKeys.swift SoundMax/PanelPlacement.swift SoundMax/Preferences.swift SoundMax/SoundMaxApp.swift SoundMax/Views/ArtworkLoader.swift SoundMax/Views/AutoEQView.swift SoundMax/Views/EQPlotView.swift SoundMax/Views/FlowSupport.swift SoundMax/Views/NowPlayingView.swift "$BASE/Render-$arch.o" -o "$BASE/program-$arch"
done
xcrun lipo -create "${parts[@]}" -output "$APP/Contents/MacOS/SoundMax"
sed -e 's/$(DEVELOPMENT_LANGUAGE)/en/' -e 's/$(EXECUTABLE_NAME)/SoundMax/' \
    -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/com.yourname.SoundMax/' -e 's/$(PRODUCT_NAME)/SoundMax/' \
    SoundMax/Info.plist > "$APP/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string uk.soundmax.SoundMaxBeta "$APP/Contents/Info.plist"
    plutil -replace CFBundleName -string "SoundMax Beta" "$APP/Contents/Info.plist"
xcrun swift -module-cache-path build/cache scripts/pack-icon.swift "$APP/Contents/Resources/SoundMax.icns"
IDENTITY="${SOUNDMAX_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
    IDENTITY="$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/{n++; hash=$2} END {if(n==1) print hash}' || true)"
fi
if [[ -n "$IDENTITY" && "$IDENTITY" != "-" ]]; then
    codesign --force --options runtime --timestamp --sign "$IDENTITY" --entitlements SoundMax/SoundMax.entitlements "$APP"
else
    echo "Local test only (ad hoc signature)"
    codesign --force --sign - --entitlements SoundMax/SoundMax.entitlements "$APP"
fi
codesign --verify --strict --verbose "$APP"
echo "Built $PWD/$APP. Quit any other SoundMax before opening."
