<img src="Sonoir.png" width="108" alt="Sonoir app icon">

# Sonoir for Mac

## What is Sonoir?

Sonoir is an intelligent, adaptive audio equaliser for macOS, designed to personalise your listening experience by understanding each individual track, your listening preferences and the audio system you’re using.

## The story behind Sonoir

Sonoir grew out of a simple frustration: constantly finding myself adjusting EQ settings as I moved between different tracks, genres and playlists. What sounded great on one track didn’t necessarily sound right on the next.

Rather than relying on static presets or broad genre classifications, I wanted to create something that genuinely understood the music being played and intelligently adapted to it, without compromising the character of the original recording.

The idea is simple: your music should sound its best, shaped by how you enjoy listening to it, regardless of what you’re playing or what you’re listening through.

## Coming next · Ask Sonoir

**Describe how you want your music to sound. Sonoir takes care of the rest.**

> “Give the bass a little more depth, but keep the vocals clear.”

With **Ask Sonoir**, you’ll be able to describe what you hear in your own words. Sonoir will turn that request into an EQ adjustment you can preview while the track plays. Compare it with your current sound, then fine-tune it with a follow-up like “a little less bass” or discard it.

If you like the change, you’ll choose where it applies. Keep it temporary, save it for that track, use it on your current speakers or headphones, or apply it everywhere. You’ll be able to undo it too.

*Ask Sonoir is in development. The public beta below doesn’t include it yet.*

## Current beta

Try an optional **three-track bass test** for each listening setup. You can keep the reference sound or let your A/B choices set the bass preference.

**[Download Sonoir Beta 16.11.2 for Apple silicon](https://github.com/shane90m/Sonoir/releases/download/v16.11.2-beta/Sonoir-16.11.2-Beta.dmg)** · [SHA-256](https://github.com/shane90m/Sonoir/releases/download/v16.11.2-beta/SHA256SUMS.txt) · [Release notes](CHANGELOG-16.11.2.md)

This is an ad hoc signed beta. Apple has not notarised it. Quit any earlier version before opening the app.

## Get started

**Updating from 16.11.1 or earlier?** Download 16.11.2 manually once. Pause playback, quit Sonoir Beta and replace it in Applications. Keep its support files to preserve settings and recordings.

Beta checks GitHub at launch and every 24 hours while running. Alerts let you download the DMG, defer for a day or skip that version. Install updates manually. Turn automatic checks off in **Settings → General**. Right-click the menu bar icon and select **Check for Updates** to see even a skipped version. GitHub receives a standard request without listening data.

On **macOS 14.4 or later**, everything you need is in one download. Version 16.11.2 requires a Mac with Apple silicon.

1. Download the disk image above and open it.
2. Drag **Sonoir Beta** into **Applications**, then open it from there.
3. Pause your music and choose your usual speakers or headphones. Start at a low volume. Click **Start processing** and allow access to system audio so Sonoir can adjust what you hear.
4. If you use a Mac headphone jack, select External Headphones as Output. Under **Settings → Audio → Listening through**, choose your actual speakers, such as **Bose Companion 3**. Choose **Calibrate** to compare three songs or **Skip** to use the 16.11 reference sound.
5. Play a favourite track. Click the **S icon** near the clock to see what Sonoir is doing. Leave **Auto EQ** on and give the song time to build.

> **Pause before quitting, stopping processing or switching speakers.** Software volume and mute stop working when you quit, so playback can suddenly get louder.

<details>
<summary><strong>My Mac won’t open the app</strong></summary>

Apple hasn’t verified this beta. If your Mac says it can’t verify the developer and you trust this download, try opening the app once, then look in **System Settings → Privacy & Security** for **Open Anyway**. If you see a warning about malware or a damaged file, stop and let me know.

</details>

<details>
<summary><strong>I’m using macOS 13 to 14.3</strong></summary>

These older versions need [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole) to pass sound from your Mac to Sonoir. Install it first. Allow microphone access for that connection, then choose **BlackHole 2ch** as the Sonoir input and your speakers or headphones as its output. Click **Start processing**.

</details>

## What works with your music

**Apple Music** gives you the full experience. Play a few songs through in the Music app on your Mac, then replay the first. Sonoir remembers each recognised recording separately and uses what it learned on the next listen. It saves those details on your Mac without recording the audio.

**Spotify, YouTube and other apps** get the equaliser too. You’ll see **System audio** because this beta only remembers individual songs in Apple Music.

## Try it with a track you know inside out

Play the same passage twice. Under **Settings → Diagnostics**, switch between **Processed** and **Flat** at a fixed volume. Both retain the limiter. Loudness matching is approximate. Choose **Normal** to resume live adjustments.

- When the bass comes in, can you still hear the shape of the kick and follow the bass line separately?
- When the chorus opens up, does the vocal hold its place? Do the drums still hit as hard?
- At a quieter volume, does the track still have the warmth and detail you enjoy?

<details>
<summary><strong>Getting the best sound from your setup</strong></summary>

- Start with the defaults. Temporarily switch off any other EQ or bass boost so you can hear what Sonoir changes.
- If your speakers plug into a monitor, your Mac may only see the display. Right-click the S icon and choose **Settings → Audio → Listening through → External speakers**.
- If you produce or DJ, try a mix of your own on a familiar system. This beta is for listening. Switch it off before making final mix decisions or playing a live set.

</details>

## Need a hand?

<details>
<summary><strong>Apple Music titles or artwork are missing</strong></summary>

Start the next song. If details are still missing, right-click the S icon and open **Settings → Accounts → Read Music details and artwork**. Allow access to Music when asked. Some tracks have no cover art available.

</details>

<details>
<summary><strong>My volume keys don’t work or the monitor responds slowly</strong></summary>

With native capture, Sonoir uses Mac volume and mute when both are writable. This depends on the selected audio output, including a monitor connected directly or through a USB-C hub. Existing reduced, muted or keyboard-controlled profiles keep software volume. A hub may appear as a new output.

If the Mac slider moves but the sound stays the same, pause playback and stop processing. In **Settings → Audio**, enable **Use software volume for this output** and restart processing. Fixed outputs use software volume automatically. Before switching back, lower Mac volume because the software level and mute will no longer apply.

For software volume, **Use volume keys for this output** is optional. Choose **Review volume key access** only if you’re comfortable granting Accessibility. The slider works without it. Disable conflicting BetterDisplay volume shortcuts for that screen.

</details>

<details>
<summary><strong>There’s no sound after waking my Mac or switching headphones</strong></summary>

Pause playback. Check that your Mac and Sonoir have the same speakers or headphones selected. Right-click the S icon, choose **Stop processing**, then **Start processing**. If you still hear nothing, quit Sonoir and reselect your usual output in **System Settings → Sound**.

</details>

<details>
<summary><strong>The bass feels too heavy or the drums lose their punch</strong></summary>

Check **Settings → Audio → Listening through** first. Then try the same passage with **Settings → Personalisation → Adapt bass and warmth to each recording** switched off. If that helps, tell me which track you tried and what changed.

</details>

## How the bass test works

In **Settings → Personalisation**, compare A and B on three different songs. Listen to both at the same volume, then choose your favourite or **Tie / unsure**. Sonoir randomises the order and estimates loudness matching. For unidentified audio, enter a distinct name for each song. These test labels stay in memory. Choose another song if there is no boost to compare.

One version removes the positive 64 Hz boost. If you prefer it twice or more, Sonoir saves that choice for the current output and speaker model. Otherwise the 16.11 reference stays active. Reset or repeat the test in Personalisation. The comparison does not adjust hardware volume or measure room acoustics.

## Tell me what you hear

**Which version would you keep listening to, and why?** Tell me the track, the moment you noticed a difference and what you were listening on. A quick message like this is ideal.

> “On my headphones, the bass felt fuller in the intro, but at 1:12 the kick lost its edge. I preferred the drop with Sonoir off.”

If you hear no difference, that’s useful too. Message me directly or [leave feedback on GitHub](https://github.com/shane90m/Sonoir/issues/new). GitHub posts are public.

Thanks for giving some of your favourite music a second listen with me.

---

<details>
<summary>Build and test from source</summary>

Use a Mac with current Apple Command Line Tools and a macOS SDK supporting process taps. No Xcode project generation is required.

```sh
git clone https://github.com/shane90m/Sonoir.git
cd Sonoir
bash Tests/run.sh
bash Tests/audit.sh
SOUNDMAX_SIGN_IDENTITY=- bash build-patched.sh
bash scripts/package-beta.sh
```

The build creates an Apple silicon app under `build/public` and a verified DMG at the repository root. Use the commands above for 16.11.2. Older Xcode project and release instructions do not apply.

</details>

[MIT licence](LICENSE) · Based on [SoundMax](https://github.com/snap-sites/SoundMax) and the [Audio EQ Cookbook](https://www.w3.org/TR/audio-eq-cookbook/).
