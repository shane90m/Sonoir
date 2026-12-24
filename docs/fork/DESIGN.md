# SoundMax · Flow

**Design goal** — Open SoundMax once to see which curve is assigned, what the app is doing to this track, and where the sound is going. Keep the ten bands directly editable.

Open [design-reference.html](design-reference.html) locally at 100% zoom. Only the rounded SoundMax panel is the product. The background, title, appearance button, state buttons and footer are review tools. Use [CLAUDE.md](CLAUDE.md) for implementation and verification.

## The default view

One macOS menu bar popover. All primary controls fit without changing tabs, expanding sections or scrolling at the default text size. Keep the same layout whether music is playing or idle.

| Order | Region | Appearance and purpose |
| --- | --- | --- |
| 1 | Header | Sliders symbol and SoundMax on the left. Settings and the EQ bypass switch on the right. |
| 2 | Now playing | 49 × 49 pt artwork, 9 pt corner radius. Title over artist · genre. Right-align one live status with a small symbol. |
| 3 | Curve controls | Assigned curve name and disclosure arrow, save (+), headphone correction, trailing Reset. Keep the assigned name visible while learning. |
| 4 | EQ | Signed gains, a single interactive curve through ten handles, frequency labels and a compact legend. |
| 5 | Volume | Quiet speaker, horizontal slider, loud speaker and a fixed-width percentage. Use the existing output's supported volume control. |
| 6 | Auto EQ | One separator, sparkle symbol, Auto EQ, matching source and a small trailing switch. Use “Playlist & genre” for the general mode. If known, show the actual source, e.g. “Genre · House”. |
| 7 | Routing | Two equal-width menus, Input then Output, separated by 10 pt. Each has an icon, secondary label, selected device and chevrons. Make the entire field clickable. |

Reserve the gear for accounts, metadata services, curve mappings, learning and memory options, output profiles, launch at login, diagnostics, help, start/stop and quit where supported. Keep custom preset deletion accessible from the preset menu. Distinguish automatic track EQ from headphone correction. The latter opens the existing headphone picker.

## Visual measurements

Use these as point targets for native views. Let the system draw the popover chrome, shadow, material and standard controls once. Follow system appearance in production.

| Element | Target |
| --- | --- |
| Panel | 434 pt wide, content-driven height, 22 pt horizontal insets, 21 top and 18 bottom. Reference outer radius 23 pt. |
| Rhythm | 26 pt header, 23 pt gap to artwork, 20 pt to toolbar, 17 pt to gains, 9 pt to plot, 10 pt to frequencies, 14 pt to legend, 20 pt to volume. |
| Type | SF system font. Title 17 semibold, brand 15 semibold, controls 12–13 medium, metadata 12 regular, status 11.5 medium, gains 11 medium, frequency and legend 10.5 regular. Use tabular numerals. |
| Controls | 26 pt icon hit areas, 16–20 pt symbols. Preset radius 7 pt. Device radius 11 pt with 10 pt horizontal and 11 pt vertical padding. |
| Plot | 156 pt between gain extremes. 1 pt vertical guides, 2 pt gain segments at 35% accent, 13 pt white handles with a subtle shadow. Keep room for the handle radius at both ends. |

| Colour role | Dark | Light |
| --- | --- | --- |
| Material approximation | #292B30 → #191A1F | #FFFFFF → #F3F4F7 |
| Primary | #F7F7F9 | #1C1D22 |
| Secondary | #ADB0BA | #646873 |
| Curve and active status | #83C9FF | #0873CE |
| Confirmed recall | #6EDEA8 | #13784B |
| Divider | White at 9% | #151C2B at 10% |

Prefer semantic system colours for native controls. Use increased contrast and opaque backgrounds when requested by macOS. Keep colour secondary to labels, symbols and line styles.

## Curve geometry and interaction

The line interpolates the ten EQ settings. It represents band gains, not a measured frequency response or a live spectrum.

- Band centres in Hz are 32, 64, 125, 250, 500, 1000, 2000, 4000, 8000 and 16000. Display the last five as 1K, 2K, 4K, 8K and 16K.
- For plot width W and height H, use x = (i + 0.5) × W / 10 for index i from 0 to 9. Use y = H × (12 − gain) / 24. The top is +12 dB, centre 0 and bottom −12 dB. Keep all columns aligned.
- Between neighbouring points use a cubic Bézier with both control points at the midpoint x, the first at the starting y and the second at the ending y. This hits the handles without overshoot.
- Draw the dotted zero guide behind the curves. Draw the effective line at 2.15 pt in accent with a soft fill fading from 25% to transparent at the plot bottom. Draw handles on top.
- When the assigned and effective values differ, show a second 1.3 pt muted dashed line with a 4 pt dash and 4 pt gap. Label the solid line “Applied EQ” and the dashed line “Assigned curve”. Hide the duplicate line and key when equal. Keep ±12 dB at the trailing edge.
- The assigned curve is the selected base. Effective values come from the engine after its processing rules. The fork describes per-track corrections up to ±3 dB. Never apply these twice or infer an unavailable base from the final gains.
- Drag anywhere in a band's column with immediate feedback. Double-click centres that band. Up and Down adjust precisely. The demo uses 0.5 dB steps. Honour the model's actual precision, suppress negative zero and show a plus sign on boosts. Reset uses the existing flat action.
- Maintain the app's policy for manual changes while Auto EQ is enabled. The demo switches to Custom and Manual for illustration. Confirm actual behaviour in source before binding gestures.

### Reproducible visual fixture

Use only in previews and tests. The sample House assignment is **+3, +5, +4, +1, −1, −2, −1, +2, +4, +3 dB**. Adjusting and Remembered add **0, 0, +0.5, +1, +1, 0, −0.5, 0, +0.5, 0 dB**. For example, 250 Hz should show +2 on the solid curve and +1 on the dashed curve. The assigned name remains House.

## Status language

Show the most relevant confirmed state. These messages are alternatives, not a mandatory sequence. Processing stopped, device errors and bypass take priority over track activity. Clear stale metadata and pending results on track changes.

| Evidence | Message | Treatment |
| --- | --- | --- |
| Engine stopped | Processing stopped | Offer Start in the gear menu |
| Selected output lost | Output unavailable | Keep output menu usable |
| EQ bypassed | EQ off | Dim graph, retain values |
| No audio detected | Waiting for audio | Quiet static text |
| Auto EQ disabled | Manual EQ | Quiet static text |
| Metadata lookup active | Identifying track… | Small activity symbol |
| Confirmed genre match without learning | House curve applied | Substitute the real name |
| Measuring current track | Learning this track | Small pulsing bars |
| Applying a correction | Adjusting EQ | Small pulsing bars |
| Stored correction successfully applied | Saved EQ applied | Checkmark and success colour |

If the engine only exposes a curve name, show that name and omit unconfirmed activity. Never use elapsed time to claim learning or completion. A found or written record alone does not prove successful recall.

## Edge cases and accessibility

- Without artwork, reserve the same square for a music symbol. Omit missing artist or genre and its separator. Show “System audio” when audio is active without identifiable metadata.
- Truncate long titles and device names before they displace controls. Provide full text in help and accessibility labels. Let the status wrap below metadata when necessary.
- Preserve HDMI software volume. Where volume is unavailable, disable the control with a short reason. Reflect hardware changes and the restored device profile.
- Give each band an adjustable VoiceOver value with frequency and signed dB. Provide keyboard focus, named icon buttons, tooltips and semantic switch states.
- Use brief transitions around 150–200 ms for track changes and automatic curve updates. Avoid tweening manual drags. Reduce Motion uses static symbols and immediate changes.
