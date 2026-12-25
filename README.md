# SoundMax+ for Mac

**SoundMax+ adjusts the sound of your music, track by track.** I’m building it so you can press play and get a sound you love from your speakers or headphones without tweaking the EQ between songs.

A little warmth can give an acoustic guitar more body. On a club track, that same boost might blur the kick and bass line. SoundMax+ listens to how the mix changes as the song builds. It takes your type of speakers or headphones into account and adjusts the balance where it can help. Sometimes it leaves the mix almost untouched.

The goal is **playback tuned to your taste**. This beta takes the first step by learning individual recordings. Learning which sound you personally prefer comes next.

**[Download SoundMax+ 16.4 Beta for Mac](https://github.com/shane90m/Soundmax-PLUS/releases/download/v16.4-beta/SoundMax-16.4-Beta.dmg)** · [Read the beta guide](https://github.com/shane90m/Soundmax-PLUS/releases/tag/v16.4-beta)

## Get started

On **macOS 14.4 or later**, everything you need is in one download. The same installer works with Apple silicon and Intel Macs.

1. Download **SoundMax-16.4-Beta.dmg** above and open it.
2. Drag **SoundMax Beta** into **Applications**, then open it from there.
3. Pause your music and choose your usual speakers or headphones. Start at a low volume. Click **Start processing** and allow access to system audio so SoundMax+ can adjust what you hear.
4. Play a favourite track. Click the **sliders icon** near the clock to see what SoundMax+ is doing. Leave **Auto EQ** on and give the song time to build.

> **Pause before quitting, stopping processing or switching speakers.** SoundMax’s volume and mute controls stop working when you quit, so playback can suddenly get louder.

<details>
<summary><strong>My Mac won’t open the app</strong></summary>

Apple hasn’t verified this beta. If your Mac says it can’t verify the developer and you trust this download, try opening the app once, then look in **System Settings → Privacy & Security** for **Open Anyway**. If you see a warning about malware or a damaged file, stop and let me know.

</details>

<details>
<summary><strong>I’m using macOS 13 to 14.3</strong></summary>

These older versions need [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole) to pass sound from your Mac to SoundMax+. Install it first. Allow microphone access for that connection, then choose **BlackHole 2ch** as the SoundMax input and your speakers or headphones as its output. Click **Start processing**.

</details>

## What works with your music

**Apple Music** gives you the full experience. Play a few songs through in the Music app on your Mac, then replay the first. SoundMax+ remembers each recognised recording separately and uses what it learned on the next listen. It saves those details on your Mac without recording the audio.

**Spotify, YouTube and other apps** get the equaliser too. You’ll see **System audio** because this beta only remembers individual songs in Apple Music.

## Try it with a track you know inside out

Play the same passage twice. Use the **switch at the top right** of SoundMax+ to turn the EQ off and back on. Keep the two versions as close in loudness as you can and leave **Auto EQ** on.

- When the bass comes in, can you still hear the shape of the kick and follow the bass line separately?
- When the chorus opens up, does the vocal hold its place? Do the drums still hit as hard?
- At a quieter volume, does the track still have the warmth and detail you enjoy?

<details>
<summary><strong>Getting the best sound from your setup</strong></summary>

- Start with the defaults. Temporarily switch off any other EQ or bass boost so you can hear what SoundMax+ changes.
- If your speakers plug into a monitor, your Mac may only see the display. Right-click the sliders icon and choose **Settings → Audio → Equipment → External speakers**.
- If you produce or DJ, try a mix of your own on a familiar system. This beta is for listening. Switch it off before making final mix decisions or playing a live set.

</details>

## Need a hand?

<details>
<summary><strong>Apple Music titles or artwork are missing</strong></summary>

Start the next song. If details are still missing, right-click the sliders icon and open **Settings → Accounts → Read Music details and artwork**. Allow access to Music when asked. Some tracks have no cover art available.

</details>

<details>
<summary><strong>My volume keys don’t work or the monitor responds slowly</strong></summary>

Try the volume slider in SoundMax+. If that works, enable **Settings → Audio → Use volume keys for this output**. Follow the permission prompt, then choose **Settings → Diagnostics → Retry volume keys**. If you use BetterDisplay, try turning off its volume shortcuts for that screen.

</details>

<details>
<summary><strong>There’s no sound after waking my Mac or switching headphones</strong></summary>

Pause playback. Check that your Mac and SoundMax+ have the same speakers or headphones selected. Right-click the sliders icon, choose **Stop processing**, then **Start processing**. If you still hear nothing, quit SoundMax+ and reselect your usual output in **System Settings → Sound**.

</details>

<details>
<summary><strong>The bass feels too heavy or the drums lose their punch</strong></summary>

Check **Settings → Audio → Equipment** first. Then try the same passage with **Settings → Personalisation → Adapt bass and warmth to each recording** switched off. If that helps, tell me which track you tried and what changed.

</details>

## What’s next

I’m exploring a one-off listening test. You’d hear two versions of the same passage at the same volume and pick your favourite. A few choices could teach SoundMax+ how much warmth, bass and brightness you enjoy, without asking you to rate every song.

## Tell me what you hear

**Which version would you keep listening to, and why?** Tell me the track, the moment you noticed a difference and what you were listening on. A quick message like this is ideal.

> “On my headphones, the bass felt fuller in the intro, but at 1:12 the kick lost its edge. I preferred the drop with SoundMax+ off.”

If you hear no difference, that’s useful too. Message me directly or [leave feedback on GitHub](https://github.com/shane90m/Soundmax-PLUS/issues/new). GitHub posts are public.

Thanks for giving some of your favourite music a second listen with me.

---

<details>
<summary>Build and test from source</summary>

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

</details>

[MIT licence](LICENSE) · Based on [SoundMax](https://github.com/snap-sites/SoundMax) and the [Audio EQ Cookbook](https://www.w3.org/TR/audio-eq-cookbook/).
