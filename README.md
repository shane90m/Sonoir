# SoundMax+ for macOS

SoundMax is a menu bar equaliser for system audio. The 16.4 beta adds automatic EQ that learns from each recognised Apple Music recording on your Mac. No developer accounts or API keys are needed.

## Try the beta on macOS 14.4 or later

**No extra audio driver is needed.** On a fresh install, SoundMax uses native system audio capture. Leave your usual speakers or headphones selected in Mac Sound settings.

Look for **SoundMax-16.4-Beta.dmg** in [Releases](https://github.com/shane90m/Soundmax-PLUS/releases). If there is no beta asset yet, use the build instructions below. GitHub's automatic source archives are for developers.

1. Drag SoundMax Beta to Applications and eject the disk image. Quit any other copy first.
2. Pause playback, check the hardware volume and open the app. This beta is ad hoc signed and unnotarised. See the [setup guide](scripts/BetaGuide.txt) for macOS approval and troubleshooting.
3. Click **Start processing** and allow system audio capture. Reopen the app if prompted.
4. Play a new song in the Mac Music app. For richer metadata and artwork, enable Music access in Settings → Accounts and approve Automation. Volume key control is optional.

**Pause playback before quitting or stopping processing.** Software mute and attenuation end when processing stops.

<details>
<summary>Older Macs and optional fallback</summary>

The current installer also runs on macOS 13 through 14.3, where [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole) and audio input permission are required. On newer Macs this is an optional fallback. If you already use native capture, leave it enabled.

</details>

## How 16.4 works

- Balanced adjusts bass and warmth using measured energy and dynamics. Device presets limit boosts. Use Settings → Audio to correct automatic device detection.
- Music playback notifications identify recordings. Availability of metadata and artwork varies. Profiles stay on the Mac, separate from the personal edition. Raw audio is not saved.
- Spotify receives system EQ. Spotify account integration and Spotify track learning are excluded from this beta. Other eligible system audio can receive temporary adjustments.
- Check Settings → Storage for profile counts and backups. Diagnostics exports a technical report locally. Review it before sharing. Updates are manual.

## Build and test

Use a Mac with current Apple Command Line Tools and a macOS SDK supporting process taps. No Xcode project generation is required.

```sh
git clone https://github.com/shane90m/Soundmax-PLUS.git
cd Soundmax-PLUS
bash Tests/run.sh
bash Tests/audit.sh
SOUNDMAX_SIGN_IDENTITY=- bash build-patched.sh
bash scripts/package-beta.sh
```

The build creates a universal app under `build/public` and a verified DMG at the repository root. Use the commands above for 16.4. Older Xcode project and release instructions do not apply.

## Testing and feedback

Please report macOS version, Intel or Apple silicon, output type, capture mode and reproduction steps in [Issues](https://github.com/shane90m/Soundmax-PLUS/issues). Keep credentials, databases and listening history private. Live playback, sleep and wake, login registration and Intel hardware still need field testing.

[Release notes](CHANGELOG-16.4.md) · [MIT licence](LICENSE) · Based on [SoundMax](https://github.com/snap-sites/SoundMax) and the [Audio EQ Cookbook](https://www.w3.org/TR/audio-eq-cookbook/).
