# SoundMax fork: project handover

Compiled 23 December 2026 from the working chat that started mid-December. This is a structured digest, not a word-for-word transcript. Source code is in `SoundMax_Source.md`.

## 0b. v12.1 cover art (23 December 2026): read this first

**Status:** v12 builds and works on Shane's Mac, but showed no artwork. v12.1 (`v12/SoundMax-v12.1.zip`) is **not yet built on a Mac**.
**Changes:** cover also fetched from Spotify's public oEmbed lookup by track ID (no sign-in); gear menu shows Spotify connection/error and whether a cover address was found. GenreRouter, SpotifyClient, ContentView only.
**Open:** cause not confirmed (likely the Web API sign-in not working, so playlist rules may be off too). oEmbed untested live. No art when Auto EQ is off or for non-Spotify audio.

## 0a. v12 "Flow" (23 December 2026)

**Status:** written, **not yet built or run on a Mac**. File: `v12/SoundMax-v12.zip`. Shane confirmed v11.1 works (roll back with `v11/SoundMax-v11.1.zip`).

**Changes (on v11.1):** Flow popover (434 pt); one editable ten-band curve with dashed assigned curve; now-playing row with cached Spotify artwork; status line; native preset/device/gear menus; speaker icon mutes; preset name no longer always "Custom". Audio folder untouched; learning rules unchanged.
- Files: ContentView, GenreRouter (read-only display state), GenreViews, SpotifyClient (artwork address), AutoEQView; new Views/EQPlotView, NowPlayingView, FlowSupport, ArtworkLoader; EQSliderView removed.
- Manual changes with Auto EQ on stay temporary (next track or next automatic adjustment replaces them; "Adjustment cleared" shows for 4 s).
- Band drags and arrow keys step 0.5 dB.

**Statuses:** Identifying track (new track lookup), Matching EQ (genre tag lookup, curve fade), [Genre] EQ applied, Learning this track (only after ~7 s of measured audio), Fine-tuning EQ, Remembered this track (saved data applied), Temporarily adjusted, Adjustment cleared, Manual EQ, EQ off, Processing stopped, Output unavailable, Adapting system audio, Waiting for Spotify.
**Not supported:** "Waiting for audio" / paused. Needs the analyser to publish when it last heard non-silent audio (and Spotify pause state published).

**Checked:** all Swift files parse; views and GenreRouter type-check against stand-in frameworks (Swift 5.10, Linux); curve geometry tested. **Not checked:** real SwiftUI/AppKit compile, appearance (dark/light), drag, keyboard, VoiceOver, menus, popovers, artwork, audio.

**Differences from prototype:** macOS corners, shadow, material, switches and slider; gear opens a native menu; status wording per Shane.

## 0. v11.1 (23 December 2026)

**Status:** v11 builds and runs on Shane's Mac (slider at 100%). v11.1 is written, not yet built there. Files: `v11/SoundMax-v11.1.zip`.

**v11.1:** removed the limiter/preamp row and the preamp setting at Shane's request (no manual per-track controls). The limiter still runs, unseen. The panel matches v10. v10 source kept as `v11/SoundMax_Source_v10.md`. Sections below describe v10.

**Shane on v10:** running (per-track "remembered" shows), no crackles, dropouts or distortion. Would like slightly more bass. Plans to move from MR4 to MR5. Volume slider 60-80%, MR4 knob about 3 o'clock, audible hiss when idle.

**Changes**
- Input callback no longer allocates; fixes a memory leak.
- Limiter (2 ms lookahead, -0.5 dBFS) after software volume. No preamp, so the slider can go up and the knob down (hiss).
- Each track gets a saved pre-EQ fingerprint, merged across plays. Tracks heard ~75 s or more are recalculated at the start of each replay and held steady.
- New tracks: checked at 0:12 then every 30 s; electronic bass boosts wait until 1:15. References learn once per track, when the track ends.
- track-memory.json is copied to track-memory.before-v11.json on first launch.

**Declined:** "Sounds great" button, manual Bass control.

**Checked:** limiter, fingerprint merge and v10 memory decoding tested with Swift 5.10 on Linux; GenreRouter type-checked against stand-in frameworks; other files only syntax-checked.

**Open:** ring buffer uses a lock and has no clock-drift handling; per-app profiles.

## 1. Current state (read this first)

| Item | Status |
|---|---|
| Latest version | **v10** (`SoundMax-patched.zip`, commit `d22cd17`) |
| Compiled or tested by Claude | **Never.** No Swift compiler was available. Only Shane's Mac verifies builds |
| Confirmed working by Shane | Auto-recovery build succeeded; ListenBrainz lookup; adaptive EQ (roughly v6 to v8) |
| Not yet confirmed | v9 (listen through the whole track) and v10 (per-track memory) |
| Next planned | **v11**, proposed but not yet approved: headroom protection, saved fingerprints, "Sounds great" button |

**First action in a new chat:** ask whether v10 built and runs without crackles or distortion.

## 2. Goal

Keep the rich, deep, undistorted sound Shane gets from BlackHole + SoundMax, fix its limitations, and get each track playing at the best EQ for his ears and speakers, with as little manual work as possible.

## 3. Setup

- **Chain:** Mac apps → BlackHole 2ch → SoundMax → LG 27UP850K monitor (USB-C) → 3.5mm → Edifier MR4
- **Mac:** MacBook Pro, Apple Command Line Tools only (no full Xcode)
- **Music:** Spotify Premium with developer access; also audio from Chrome/YouTube
- **Desk:** 1.6 m × 1 m, against a wall
- **Ruled out:** plugging the MR4 into the Mac's own jack or a USB-C adapter
- **Tried and liked less:** SoundSource, SoundMarshal, CoreEQ, eqMac
- **Upstream repo:** https://github.com/snap-sites/SoundMax

## 4. Why the original sounds good

Based on reading the source:
- 10 peaking biquads (32 Hz to 16 kHz), Q 1.4.
- Mac volume keys turn down BlackHole before the EQ, which can leave headroom.
- No limiter and no auto-gain. The MR4 knob sets final loudness.
- Part of "richer" is simply louder.

Alternatives researched: FineTune (per-app volume and EQ, macOS 15+), SystemEQ for Mac, SoundSource, and the SoundMaxx fork (handles device loss, does not switch back automatically).

**Still unsolved from the original request:** per-app EQ profiles (for example Chrome and Spotify separately).

## 5. What was built

| Version | Change |
|---|---|
| v1 | Auto-recovery: auto-start, device reconnect, wake/unlock restart, watchdog with backoff. Fixed original bug where EQ started flat |
| v2 | Builds with Command Line Tools (replaced `@State` / `@FocusState`) |
| v3 | Auto EQ by Spotify playlist and genre, with smooth fades |
| v4 | MusicBrainz replaced Last.fm (Last.fm API keys need a Pro subscription) |
| v5 | ListenBrainz track tags, MusicBrainz fallback |
| v6 | Adaptive per-track EQ with learned per-curve references |
| v7 | Discogs release styles for niche electronic music |
| v8 | Dark/R&B and Indie curves, playlist fallback curves, more tag rules |
| v9 | Adaptive keeps measuring; electronic curves wait past the intro |
| v10 | Per-track memory on disk |

## 6. How it works now

**Choosing the base curve, in order**
1. Playlist rule, if the playlist has a fixed curve (or "Normal curve")
2. ListenBrainz tags
3. Discogs styles
4. MusicBrainz artist tags
5. The playlist's fallback curve
6. The normal LG device-profile curve

**Adaptive correction**
- Measures pre-EQ audio (8192-point FFT, 10 bands, relative to 500 Hz to 2 kHz).
- Compares with the running average for that curve; uses the library-wide average until the curve has 5 tracks.
- Correction is half the difference, smoothed, in 0.5 dB steps, max ±3 dB (16K: −2/+2; 32 Hz boost max +1).
- Check times: house, deep house, bass music at 1:15, 2:00, 3:00. Others at 0:12, 0:45, 1:30, 2:30.
- Learns once per track, at the first check at or after 1:30.
- Chrome/YouTube audio is adjusted every 20 s but never learned from.

**Track memory**
- `~/Library/Application Support/SoundMax/track-memory.json`, capped at 20,000 tracks.
- Stores genre tags, finished correction per curve, and a learned flag.
- "Reset learning" clears corrections and flags, keeps tags.

## 7. Curves

Bands: 32, 64, 125, 250, 500, 1K, 2K, 4K, 8K, 16K (dB). Hip hop is Shane's own setting; the rest are Claude's untuned estimates. These are code defaults; Shane may have saved changes in the app.

| Curve | Gains |
|---|---|
| Hip hop / Trap | 2, 5, 4, 1, 0, 0, 0, 0, 1, 1 |
| UK rap & grime | 1, 4, 3, 0, −1, 0, 1, 2, 1, 1 |
| House | 1, 4, 3, 0, −1, 0, 0, 1, 2, 2 |
| Deep house | 2, 4, 3, 1, 0, −1, 0, 0, 1, 1 |
| Mellow / soul | 1, 3, 2, 1, 0, 0, 0, −1, 0, 1 |
| Bass music | 3, 4, 2, −1, −1, 0, 1, 2, 2, 1 |
| Metal | 0, 2, 3, −1, −1, 0, 1, 1, 1, 0 |
| Dark / modern R&B | 2, 4, 2, 0, −1, −1, 0, 0, 0, 0 |
| Indie / alt rock | 1, 2, 2, 0, 0, 0, 1, 1, 1, 1 |

## 8. Playlists

"Fallback" is used only when the rule is "By track genre" and no tags match. Saved rules in the app override code defaults; Shane changed some by hand, so **check his actual settings**.

| Playlist | What's in it | Code default | Fallback |
|---|---|---|---|
| House vibe | Mixed: deep, tech, techno, mellow, minimal | By genre | House |
| Mellow House | Mixed house | By genre | Deep house |
| Moody House | Mixed house | By genre | Deep house |
| DEEP HOUSE OLD | Mixed house | By genre | Deep house |
| Deep & Dark | Sensual, moody, bassy: trip hop, dark R&B, some house (Tricky, FKA twigs, MOVEMENT) | By genre | Dark R&B |
| Close Quarters | Modern R&B (Giveon, SZA, Brent Faiyaz, Drake) | By genre | Dark R&B |
| R&B | R&B | By genre | Dark R&B |
| Drake & Drive | Drake, rap and R&B | By genre | Hip hop |
| Feed your soul | Melodic electronic and house (Maribou State, Catching Flies) | By genre | Deep house |
| Juls x Shane Afterhours | Indie, alt rock, darkwave (not house) | By genre | Indie |
| Running | Phonk, slowed/sped-up edits, indie, rock | By genre | Bass music |
| The Calm | Ambient, neoclassical, soundtrack | Mellow | Mellow |
| Rap UK, Grime Old, Nafe Bangers | UK rap and grime | UK rap | UK rap |
| Heavy Metal | Metal | Metal | Metal |
| Dubstep, Drum & Bass | Bass music | Bass music | Bass music |
| Trap | Trap | Hip hop | Hip hop |
| My Shazam Tracks, You | Mixed | By genre | Normal |

## 9. Known issues and open risks

1. **Clipping / no headroom (most important).** Curve boosts peak around +2.6 to +6.2 dB, and up to about +10 dB with a strong adaptive bass boost. There is no preamp or limiter. Interim advice: lower the Mac volume and raise the MR4 knob. Claude earlier advised the opposite; that was wrong.
2. **Stale corrections.** A saved correction is frozen, including ones made against an early, rough average. Fix: save the track's 10-band fingerprint and recalculate on each replay.
3. **Averages, not taste.** Adaptive aims for the typical track, not what Shane likes.
4. **Very low Mac volume** can fall below the silence threshold ("not enough audio to measure"). Raising level calibration should be solved together with issue 1.
5. **Sub-genre gaps** for niche tracks remain possible.
6. **No backup.** Code is only in the zip and a temporary workspace. Push it to Shane's own GitHub.

## 10. Backlog

**v11 (proposed)**
1. Headroom protection: auto preamp per curve plus a safety limiter
2. Save fingerprints, recalculate corrections on replay
3. "Sounds great" button: those tracks become the target

**v12**
4. Learn from slider changes (per-genre taste offset)
5. Compare each track with its 10 most similar-sounding tracks instead of its genre

**Later ideas**
- Blind, volume-matched A/B test
- Measure the drop separately from intros and breakdowns
- Measure punch and compression, not just tone
- Room measurement (measurement mic + Room EQ Wizard)
- Global speaker correction: small cut near 500 Hz; 3 kHz lift only if a 2 kHz vs 3 kHz tone test shows a dip
- Spectral fallback: pick the curve from audio when no tags exist
- Per-app profiles

**Rejected or weak**
- Last.fm (needs Pro)
- Beatport API (approved partners only; workaround is fragile)
- Spotify audio features/analysis (closed to new apps)
- AcousticBrainz (stopped collecting in 2022)
- Apple 30-second previews (terms reportedly restrict use to promotion)

## 11. Speaker upgrade notes

- **Order:** free changes first (MR4 Monitor mode, rear Low/High at 0 dB, Spotify EQ off, tilt and wall spacing), then a used sub with a high-pass filter (e.g. PreSonus Eris Sub 8BT), then judge the speakers.
- **If replacing:** MR5 is the sensible step (keeps RCA). MR4.5 not worth it for this setup.
- Prices and review scores from Shane's research were **not** verified.

## 12. Build and install

1. Delete the old unzipped folder.
2. Unzip `SoundMax-patched.zip`.
3. Run `bash build-patched.sh` in that folder.
4. Paste any errors into the chat.

Bundle ID stays `com.yourname.SoundMax`, so settings carry over.

**Tokens** (entered in the ⚙︎ panel, stored in the macOS keychain): Spotify refresh token via sign-in (redirect `http://127.0.0.1:43821/callback`), ListenBrainz user token, Discogs personal token. Never paste tokens into a chat or project file.

## 13. Lessons for whoever works on this

- Say plainly when something is untested.
- Don't guess a playlist's contents from its name; ask or look.
- `@State` / `@FocusState` macros fail with Command Line Tools. Use `@StateObject` + `ObservableObject`.
- Keep the real-time audio callback minimal. It only copies samples for analysis.
