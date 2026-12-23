# Vocaster Feedback design

## Related work: AccessCaster

Shaun Preece's [AccessCaster](https://github.com/ShaunPreece/AccessCaster) is a useful pattern, but its RODE-specific USB HID protocol and Windows-only speech implementation are not suitable transports for Vocaster. It is GPLv3; this project takes design inspiration, not copied implementation. See the author's [project guide](https://github.com/ShaunPreece/AccessCaster/blob/main/docs/PROJECT_GUIDE.md) and [announcements settings](https://www.slightperception.com/apps/accesscaster/userguide/app-settings/).

Patterns we adopt:
- Discover the firmware's supported properties before assigning semantics. Capture changes while users operate one control at a time. Document negative results and the exact test rather than guessing.
- Keep one session owner and one serialized USB transport. Publish state from hardware, not guessed state from requested commands.
- Make settings device/firmware aware. A capability table should define each property's name, type, range, source and verification status. Fail closed on unknown firmware; disconnection means unknown, never unmuted.
- Pure state model and independent announcer. Prefer recent changes over stale queues; wait briefly for gain movement to settle. Immediate mute events and reminder tone, configurable per input. No recording, online services, or speech during automated tests.
- Keep speech and cues separate from the screen reader, with selectable audio output, voice, volume and cue preferences. Never silently switch to the system default if a selected device is unplugged, because that may place private speech in the recording/call mix.
- Native accessible controls, keyboard navigation, menus in the tray/menu bar, status on demand, persistent preferences, opt-in login launch. Use actual screen-reader tests on macOS with VoiceOver and Windows with JAWS/NVDA/Narrator.
- If writable controls are added later, first offer a baseline backup, require intentional Apply for consequential settings (especially phantom power and routing), and verify read-back. First release is read-only monitoring.
- No guessed direct writes, driver replacement, firmware modification or test modes.

## App structure

1. Device backend: one native USB control reader (currently C + libusb on Mac; Windows driver transport to validate). Vendor control interface only; no access to raw audio streams needed for basic state.
2. Hardware state schema: structured snapshots, known/unknown/disconnected, device and firmware identity. Capability manifest records map names and test evidence. Future on-device map parsing allows supporting firmware variants without hardcoding unverified offsets.
3. Event model: shared across platforms. Detect mute, processing, gain, power and other state changes and route to feedback. The Rust core (`crates/accessvocaster-core`) is tested with simulated transitions; no audio is played by tests.
4. Speech/cue service: one non-blocking audio queue with priority for mute. Separate platform output selection and speech rendering. Prefer output separate from Vocaster's call/recording mixes; provide explicit warning if the user selects Vocaster.
5. UI: accessible desktop app, native or wxPython after verifying actual VoiceOver behavior; grouped sections Inputs, Monitoring, Bluetooth, Mix and Announcements. Status menu and global read-status/announcements hotkeys.
6. Packaging: standalone Mac app and Windows installer, no requirement for users to install Python or development tools. Windows hardware testing is required; avoid replacing audio drivers.

## Verified capabilities: the author's Vocaster Two, 23 December 2026

USB VID/PID 1235:8217, hardware/firmware identifier 1769, separate interface 3 (0x83 interrupt endpoint). Claiming it did not claim audio interfaces 0–2. Vocaster Hub not required. Device map reported a 4,009-byte compressed descriptor, decoded successfully. USB notifications, firmware-specific register fields and read-only command paths match the Linux driver.

| Feature | Finding |
| --- | --- |
| Host mute | Verified physically: muted -> unmuted -> muted. |
| Guest mute | Read independently; physical transition not yet tested. |
| Host and Guest gain | Read 58 and 27 dB at initial snapshot; changing gain knob still to test in isolation. |
| Enhance | Physically observed separate Host/Guest changes, including linked compressor/EQ flags. |
| DSP presets | Mapped, current indices read; names/physical transitions require validation. |
| Phantom power | Both off reported; do not toggle merely to test, as it could affect the mic. |
| Auto Gain | Current active flag and result read separately for each; no test run started. |
| Headphone and speaker mute | Mapped software mute bitfield; baseline 0. Separate from physical headphone volume. |
| Host and Guest volume knobs | Output volume/track/pot fields remained zero throughout the first and second captures. Physical output volume appears not to be digitally reported; confirm knob identities and test if needed. |
| Selected microphone | Raw front-panel status exists, baseline 3. No selected-mic transition verified. Do not label unknown value. |
| Bluetooth | Read power field 1 and volume 30 (0–30 range); no transition verified. No explicit connected/paired result in capability map; cannot equate power with connected. |
| Mix | Read 12 channel mute/level fields (Host, Guest, Aux L/R, Bluetooth L/R, Loopback 1/2 L/R, Show Mix L/R). |
| Compressor, EQ, prefilter | Map defines per-channel parameters and enable flags; Enhance test changed compressor/filter/EQ flags as expected. |
| Device-specific details | LED configuration and version fields are available, but not equivalent to actual lit LEDs or button presses. No factory-test mode or flash writes. |

## Acceptance criteria

- Repeated hardware mute toggle announces correct microphone and direction with current state.
- While muted reminder tone follows configured period; unmute/disconnect stops reminders immediately.
- Rapid dial adjustments do not build a backlog; final gain is announced once.
- Each optional announcement class can be turned off.
- Voice/output/volume can be selected independently, with a test tone and no accidental call mix fallback.
- Read-status shortcut and menu work without bringing the window to foreground.
- Real audio remains usable with reader running, and unplug/reconnect is handled safely.
- Both macOS and Windows screen-reader workflows tested before public release.

### Additional read-only hardware verification
- Full crosspoint routing read: 34 source/destination entries returned.
- Mix 0: all 14 input gain values returned. Other rows use the same documented command shape, not yet individually validated.
- Hardware-level query: 34 raw meter values returned. Some unconnected/duplicated destinations may have invalid readings; map each active route before announcing levels or clipping.
- During a second wide trace of nearly all operational state, physical Enhance toggles were detected without changes to output track/volume/pot fields. No Bluetooth power/volume transition was observed. A deliberate phone disconnect/reconnect test is needed before claiming support for connection status.
- Default macOS input, output and system output remain Vocaster Two USB; CoreAudio lists 14 input and 4 output channels. Available alternative output includes the built-in speakers; captions must warn that routing speech to the Vocaster may put it in a recording or call mix.

### 0.2 live testing (23 December, afternoon)
- The author confirmed initial feedback was audible but slow, and asked for the menu bar to use an icon rather than text.
- Local `say` file rendering for one short mute phrase took about 1.07 seconds before playback. Cache 208 fixed phrases at build time (mute, Enhance, input gain 0–70 dB, input selection, phantom, Auto Gain, Bluetooth volume/power). Mute cue shortened to about 140 ms total; common phrases play directly with no per-event process. Poll sleep reduced from 200 to 60 ms; adjacent registers grouped; gain settles for 180 ms, and lower priority gain events are no longer discarded merely because mute speech is playing. End-to-end perceived timing still needs the author's follow-up feedback. Cache uses the system voice at build time; future settings should support user-selected voices and rebuilding the cache.
- Host select moved front-panel state 3 to 0; Host gain moved 58→63→58 dB. Guest select changed 0 to 1; Guest gain 27→32→29 dB. Both physical gain changes and selection can now be announced (other front-panel codes not guessed).
- Turning Host then Guest headphone knobs produced no observable register changes in the operational-state trace. This indicates physical monitor level is probably analogue or otherwise not exposed to this USB protocol; do not claim a volume reading. Focusrite's hardware guide confirms these two dials set listening levels, distinct from the digitally mirrored mic gain: https://userguides.focusrite.com/hc/en-gb/articles/26905080984338-Vocaster-Two-hardware-features
- Bluetooth power 1, volume 30 read; added distinct power and volume events, not paired/connected assertions. Physical Bluetooth transitions still need validation.
- Square microphone icon (slashed on Host mute, unslashed on live), full VoiceOver accessibility label and status menu. Built, signed, verified direct USB state and restarted app successfully. Seven automated state tests passed; actual VoiceOver and output isolation still require user confirmation.
