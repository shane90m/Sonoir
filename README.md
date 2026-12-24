# SoundMax+

A free equalizer for your Mac. It sits in the menu bar (the strip at the top of the screen) and changes how everything on your Mac sounds: Spotify, YouTube, films and more.

**You don't need Terminal or any technical knowledge.** Allow about 10 minutes.

## What you need

- A Mac with macOS 13 (Ventura) or newer. To check, click the Apple menu (top left) and choose **About This Mac**.
- Your Mac's login password.
- Speakers or headphones.

## Install

### 1. Install BlackHole (free)

BlackHole is a small add-on that passes your Mac's sound to SoundMax.

1. Go to [existential.audio/blackhole](https://existential.audio/blackhole/) and follow the page to get the **BlackHole 2ch** installer. It may email you the download link.
2. Quit any apps that are playing sound.
3. Double-click the downloaded file and click **Continue** until it finishes. Enter your password if asked.
4. Restart your Mac.

### 2. Download SoundMax

1. Go to the [SoundMax+ download page](https://github.com/shane90m/Soundmax-PLUS/releases/latest).
2. Under **Assets**, click the file ending in **.dmg**. Ignore the "Source code" files.
3. Open your **Downloads** folder and double-click the file.
4. Drag **SoundMax** onto the **Applications** folder.

### 3. Open it the first time

SoundMax is a free hobby app that hasn't been checked by Apple, so your Mac will block it once. Only carry on if you downloaded it from the page above.

1. Open your **Applications** folder and double-click **SoundMax**.
2. A warning appears. Click **Done** (not "Move to Bin").
3. Click the Apple menu, then **System Settings**, then **Privacy & Security**.
4. Scroll down to **Security** and click **Open Anyway** next to SoundMax. The button stays for about an hour; if it has gone, repeat step 1.
5. Enter your password, then confirm that you want to open it.
6. When asked to use the **microphone**, click **Allow**. This is how macOS describes reading sound from BlackHole.

On macOS 13 or 14 you can instead hold **Control**, click SoundMax, choose **Open**, then **Open** again.

### 4. Connect the sound

1. Open **System Settings**, then **Sound**, then **Output**, and click **BlackHole 2ch**. Silence at this point is normal.
2. Click the **sliders icon** in the menu bar to open SoundMax.
3. Set **Input** to **BlackHole 2ch**.
4. Set **Output** to your speakers or headphones.
5. Play some music. If you hear nothing, click the **gear** and choose **Start processing**.

To have it ready every time you turn on your Mac, click the **gear** and choose **Launch at login**.

## Using it

- **Change the sound:** drag the points on the curve up or down.
- **Turn the EQ on or off:** use the switch at the top right.
- **Change the volume:** use the SoundMax volume slider. If it is greyed out, use your speakers' own volume or your Mac's volume keys.

## Optional: automatic EQ for Spotify

SoundMax works without this. Connecting Spotify lets it choose a sound for each song. You need Spotify Premium.

1. Go to the [Spotify developer dashboard](https://developer.spotify.com/dashboard), log in and click **Create app**.
2. Type any name and description. In **Redirect URI**, paste `http://127.0.0.1:43821/callback` and click **Add**.
3. Tick **Web API**, accept the terms and click **Save**.
4. Copy the **Client ID** shown in the app's settings.
5. In SoundMax, click the **gear**, choose **Accounts, curves and learning**, paste the Client ID and click **Connect Spotify**.

## If something goes wrong

| Problem | What to do |
|---|---|
| No sound | Check that **System Settings > Sound > Output** is **BlackHole 2ch**, then check **Output** inside SoundMax. Click the gear and choose **Stop processing**, then **Start processing**. |
| Sound, but the EQ does nothing | Your Mac is sending sound straight to the speakers. Choose **BlackHole 2ch** as the Mac's output again. |
| You clicked **Don't Allow** for the microphone | Go to **System Settings > Privacy & Security > Microphone** and switch **SoundMax** on. |
| You want your normal sound back | Choose your speakers in **System Settings > Sound > Output**, then quit SoundMax from the gear menu. |

**To remove SoundMax:** quit it, drag it from **Applications** to the Bin, and choose your speakers as the Mac's output. BlackHole has [its own removal steps](https://github.com/ExistentialAudio/BlackHole#uninstallation-instructions).

## For developers

With Apple's Command Line Tools installed, download this repository and run `bash build-patched.sh`.

SoundMax+ is based on [SoundMax by snap-sites](https://github.com/snap-sites/SoundMax).

## License

MIT License - See [LICENSE](LICENSE) file for details.

## Acknowledgments

- [BlackHole](https://github.com/ExistentialAudio/BlackHole) by Existential Audio - Virtual audio driver
- [Audio EQ Cookbook](https://www.w3.org/2011/audio/audio-eq-cookbook.html) by Robert Bristow-Johnson - Biquad filter coefficients
- Built with SwiftUI and Core Audio
