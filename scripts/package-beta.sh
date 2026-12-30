#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "$PWD/build/pack.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/stage"
app="$tmp/stage/Sonoir Beta.app"
ditto build/public/Sonoir.app "$app"
bin="$app/Contents/MacOS/Sonoir"
codesign --verify --strict --deep "$app"
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = uk.shane90m.sonoir.beta
test "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = 16.11.2
archs=$(xcrun lipo -archs "$bin")
[[ "$archs" == arm64 ]]
xcrun nm -u "$bin" > "$tmp/imports"
if grep -E '_Sec(Item|Keychain)' "$tmp/imports"; then
    echo "Unexpected Keychain dependency in beta" >&2
    exit 1
fi
ln -s /Applications "$tmp/stage/Applications"
cp scripts/BetaGuide.txt "$tmp/stage/READ ME FIRST.txt"
cp LICENSE "$tmp/stage/LICENSE.txt"
find "$tmp/stage" -type f
raw="$tmp/raw.dmg"
hdiutil create -srcfolder "$tmp/stage" -fs HFS+ -format UDRW -volname 'Sonoir Beta' "$raw"
python3 - "$raw" "$bin" <<'PY'
import sys,pathlib
image,binary=[pathlib.Path(p).read_bytes() for p in sys.argv[1:]]
assert binary in image
for value in ['uk.shane90m.sonoir.personal','/Users/','com.yourname.SoundMax','SoundMax/recordings-v16']:
    assert value.encode() not in image, value
assert b'SoundMax Beta/recordings-v16' in binary
assert b'Bose Companion 3' in binary
assert b'Which sound do you prefer?' in binary
PY
hdiutil convert "$raw" -format UDZO -o "$tmp/Beta.dmg"
hdiutil verify "$tmp/Beta.dmg"
# Verify the actual distribution image, including filesystem metadata.
mkdir "$tmp/readback"
(
    hdiutil attach -readonly -nobrowse -mountpoint "$tmp/readback" "$tmp/Beta.dmg"
    trap 'hdiutil detach "$tmp/readback"' EXIT
    codesign --verify --strict --deep "$tmp/readback/Sonoir Beta.app"
    cmp "$bin" "$tmp/readback/Sonoir Beta.app/Contents/MacOS/Sonoir"
    cmp scripts/BetaGuide.txt "$tmp/readback/READ ME FIRST.txt"
)
mv "$tmp/Beta.dmg" Sonoir-16.11.2-Beta.dmg
shasum -a 256 Sonoir-16.11.2-Beta.dmg
