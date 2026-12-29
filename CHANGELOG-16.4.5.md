# Sonoir 16.4.5 beta

This build tests a fix for volume keys that stop responding during playback. Sonoir now handles volume keys separately from the player window and checks the listener even when the Mac stays awake. Escape closes Settings.

If the volume popup disappears, check Settings → Diagnostics before choosing Retry volume keys. Note the interruption and renewal counts and whether the slider still works.

Pause playback before quitting or replacing the app. Software mute and volume control end when processing stops. Quit any older copy, then open Sonoir-16.4.5-Beta.dmg and drag Sonoir Beta into Applications. This test build is unnotarised.

[Listening and setup guide](https://github.com/shane90m/Sonoir#readme)

Sonoir Beta now has its own macOS identity. Quit older copies first. On first open it copies existing beta preferences and continues using the same local track library. You may need to allow audio capture again and re-enable Launch at login. Check the volume before playing.

Keyboard control is optional. The volume slider works without broad Mac control. Only review keyboard access in Settings → Audio if you want Sonoir to handle volume and mute keys. Never grant Full Disk Access for Sonoir.
This beta excludes saved service credentials. Packaging checks both architectures for Keychain calls.
