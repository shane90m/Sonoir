#!/bin/bash
# Build only. No installation, running process or audio route changes.
set -euo pipefail
cd "$(dirname "$0")"
SDK=$(xcrun --sdk macosx --show-sdk-path)
arch=arm64
APP="build/public/Sonoir.app"
FLAGS="-D PUBLIC_RELEASE"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BASE=$(dirname "$APP")
TARGET="$arch-apple-macos13.0"
xcrun clang -std=gnu11 -Wall -Werror -O3 -target "$TARGET" -isysroot "$SDK" -c Sonoir/Audio/Render.c -o "$BASE/Render-$arch.o"
xcrun swiftc $FLAGS -module-cache-path build/cache -O -parse-as-library -sdk "$SDK" -target "$TARGET" -import-objc-header Sonoir/Audio/Render.h \
  Sonoir/Audio/AudioEngine.swift Sonoir/Audio/Headroom.swift Sonoir/Audio/MixPlan.swift Sonoir/Audio/NativeCapture.swift Sonoir/Audio/Recording.swift Sonoir/Audio/SpectrumAnalyzer.swift Sonoir/ContentView.swift Sonoir/Genre/AdaptiveEQ.swift Sonoir/Genre/Discogs.swift Sonoir/Genre/GenreCurves.swift Sonoir/Genre/GenreRouter.swift Sonoir/Genre/GenreViews.swift Sonoir/Genre/LocalPlayback.swift Sonoir/Genre/MusicTrack.swift Sonoir/Genre/SpotifyClient.swift Sonoir/Genre/TrackMemory.swift Sonoir/Models/AudioDeviceManager.swift Sonoir/Models/AutoEQManager.swift Sonoir/Models/DeviceProfile.swift Sonoir/Models/EQModel.swift Sonoir/Models/EQPreset.swift Sonoir/Models/LaunchAtLogin.swift Sonoir/Models/VolumeKeys.swift Sonoir/PanelPlacement.swift Sonoir/Preferences.swift Sonoir/SonoirApp.swift Sonoir/BetaUpdates.swift Sonoir/Views/ArtworkLoader.swift Sonoir/Views/AutoEQView.swift Sonoir/Views/EQPlotView.swift Sonoir/Views/FlowSupport.swift Sonoir/Views/NowPlayingView.swift "$BASE/Render-$arch.o" -o "$APP/Contents/MacOS/Sonoir"
[[ $(xcrun lipo -archs "$APP/Contents/MacOS/Sonoir") == arm64 ]]
sed -e 's/$(DEVELOPMENT_LANGUAGE)/en/' -e 's/$(EXECUTABLE_NAME)/Sonoir/' \
    -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/uk.shane90m.sonoir.beta/' -e 's/$(PRODUCT_NAME)/Sonoir/' \
    Sonoir/Info.plist > "$APP/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string uk.shane90m.sonoir.beta "$APP/Contents/Info.plist"
    plutil -replace CFBundleDisplayName -string "Sonoir Beta" "$APP/Contents/Info.plist"
    plutil -replace CFBundleName -string "Sonoir Beta" "$APP/Contents/Info.plist"
xcrun swift -module-cache-path build/cache scripts/pack-icon.swift "$APP/Contents/Resources/Sonoir.icns"
IDENTITY="${SONOIR_SIGN_IDENTITY:-${SOUNDMAX_SIGN_IDENTITY:-}}"
if [[ -z "$IDENTITY" ]]; then
    IDENTITY="$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/{n++; hash=$2} END {if(n==1) print hash}' || true)"
fi
if [[ -n "$IDENTITY" && "$IDENTITY" != "-" ]]; then
    # Local signing identities need no network timestamp.
    stamp=(--timestamp=none)
    if security find-identity -v -p codesigning | grep -F "$IDENTITY" | grep -q 'Developer ID Application:'; then stamp=(--timestamp); fi
    codesign --force --options runtime "${stamp[@]}" --sign "$IDENTITY" --entitlements Sonoir/Sonoir.entitlements "$APP"
else
    echo "Local test only (ad hoc signature)"
    codesign --force --sign - --entitlements Sonoir/Sonoir.entitlements "$APP"
fi
codesign --verify --strict --verbose "$APP"
echo "Built $PWD/$APP. Quit any other Sonoir or SoundMax before opening."
