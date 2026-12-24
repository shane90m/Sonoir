# SoundMax development instructions

Implement **Flow** in the existing native macOS menu bar app. Read [DESIGN.md](DESIGN.md), inspect [design-reference.html](design-reference.html) and read the repository README, especially the personal fork notes. Preserve other repository instructions and existing user changes.

## Before editing

1. Inspect the working tree, project configuration and build scripts. Identify the real app entry point, views, observable models, audio routing and adaptive services. The README names SoundMaxApp.swift, ContentView.swift, EQSliderView.swift, EQModel.swift and AudioDeviceManager.swift as starting points. Verify these against the current fork.
2. Trace the source of each displayed value and the existing action for each control. In particular, identify the base curve, effective gains, track identity, active measurement, correction application, memory recall, bypass, engine running state and output volume.
3. Present a short plan before edits. List affected files, bindings, missing signals and regression risks. Continue through the requested work unless a real product decision is needed. Preserve current behaviour when the mock and source disagree. Flag any conflict that affects what a user hears.

## Scope and guardrails

- Build native SwiftUI with AppKit where the host already requires it. Keep the menu bar lifecycle and current deployment target. The fork README specifies macOS 13+. Avoid new dependencies, web views and bundled HTML.
- The HTML panel defines appearance. DESIGN.md defines interaction and copy. The existing implementation governs DSP, routing, persistence and manual overrides. The surrounding review controls, embedded artwork, sample devices, headphone values, state buttons and menus are demo fixtures. Keep them out of production.
- Reuse existing actions. Avoid duplicating state or writing displayed effective gains back as the base curve. Preserve the difference between bypassing EQ, disabling Auto EQ, stopping the engine and quitting.
- Keep audio callbacks free of UI work, allocations introduced by this redesign, network calls, locks and disk I/O. Consume existing observable data on the main actor. If necessary, expose a small read-only snapshot outside the real-time callback. Keep redraws local to the plot.
- Protect track memory, custom presets, device profiles, Keychain storage and recovery after sleep, unlock or unplugging. Keep credentials out of source, logs, screenshots and fixtures.
- Do not change gain limits, filtering, learning algorithms, profile formats or the audio signal path to match a mock. The README flags possible clipping, no limiter or preamp, and saved corrections that are not recalculated. Preserve these boundaries and report separate issues.
- The fork README marks whole-track measurement and memory as build-unconfirmed. Verify current code. Never fake progress, success or a playing track. Discard asynchronous results for an old track. If the model exposes only final gains, show a single honest curve and describe the missing signal.

## Implementation order

1. Establish a baseline build, record existing errors and inventory all actions before replacing UI. Inspect build-patched.sh first. The fork documents `bash build-patched.sh` from the repository root. Use the actual checked-in workflow if it differs. Avoid installation, signing, release or system routing changes unless requested.
2. Lay out the single popover with native typography, symbols, material and both appearances. Keep the main controls visible at once. Move secondary functions into the existing settings surface without losing access.
3. Implement the editable plot with a shared geometry function for paths, handles, labels and gestures. Test min, zero, max, fractional values and the dual-curve example in DESIGN.md.
4. Bind track, artwork, match source, status and correction visibility to actual state. Add only supported states. Use fixtures in previews or tests for unavailable hardware and rare transitions.
5. Connect presets, headphone picker, volume, Auto EQ, bypass and routing. Check profile restoration and stale selection handling. Build after each independently testable change.
6. Compare the native panel at 434 pt with the HTML panel at 100% zoom in dark and light appearances. Check spacing, baseline alignment, curve geometry, switches and truncation. Correct discrepancies before adding decorative changes.

## Acceptance checklist

- [ ] Default popover exposes all ten bands, curve name, status, volume, preset tools, Auto EQ, input and output without tabs or scrolling.
- [ ] All ten handles, numeric gains and paths stay aligned during drag, arrow input, double-click, reset, preset changes and bypass. No jump when changing modes.
- [ ] The reference fixture shows +2 dB effective at 250 Hz and +1 dB assigned. Equal curves collapse into one. A missing base never produces a fabricated overlay.
- [ ] Test first listen, saved recall, rapid track changes, unavailable metadata, idle, manual override and stopped processing. Report unsupported states explicitly.
- [ ] Verify preset save/load/delete, headphone correction, launch at login, account settings, profile controls, start/stop and quit remain reachable.
- [ ] Check HDMI software volume, output changes, reconnection, sleep/wake and device loss on available hardware. Reopen the popover repeatedly to check duplicate observers and lost state.
- [ ] Check long names, no artwork, light/dark, keyboard navigation, VoiceOver, increased contrast and reduced motion.
- [ ] Review the final diff for unrelated changes, secrets, fixtures in production and accidental DSP changes.

Finish with the changed files, build command and result, tests performed, visual differences and remaining gaps. Distinguish preview tests, source review and live audio verification. Do not claim hardware or track-memory behaviour passed based on a successful compile alone.
