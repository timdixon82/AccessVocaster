# Design: AccessVocaster

Status: draft for Tim's review, Jacob and Sean. Tier 2. Date: 2026-12-23. Author: Simon.
Mockup mode: D (no mockup). Everything is described in text.

## Change list (revision 2)

Applies screen-reader-sim.md findings 1 to 10 and Tim's answers Q14, Q15, Q16, Q20, Q23.

1. Finding 1: menu bar labels shortened, state first (section 2).
2. Finding 2: Output group focus order fixed and warning tied to the pop-up by an accessibility description (section 5).
3. Finding 3 and Q16: spoken word "live" kept; real-voice test plan and fallback "unmuted" with a pause added (section 7).
4. Finding 4: menu item renamed "Reminder while muted"; Settings keeps "Muted reminder" (sections 2 and 5).
5. Finding 5: Host gain and Guest gain wrapped in a named group (section 5).
6. Finding 6: duplicate "Launch at login" static text removed (section 5).
7. Finding 7: shortcut recorder given a role and a value (section 5).
8. Finding 8: "Host Enhance is on" wording (section 7).
9. Finding 9: no change needed; welcome default stays "Choose output".
10. Finding 10: tray tooltip is not relied on; the accessible name and menu status line carry the state; JAWS verification added (section 3).
11. Q14: native and unbranded confirmed (design basis, section 12).
12. Q15: reminder tone allowed up to 300 ms; mute and unmute stay under 200 ms (section 6.2).
13. Q20: tone and speech start together, replacing "tone first" (design basis, principle 1, section 6).
14. Q23: global hotkeys are set by the user and unset by default; default keys removed (section 4).

## Design basis and brand note

`docs/brand.md` does not exist in this repository. Brand and visual choices below therefore cite `requirements.md` (the Accessibility, Mac section, and Part 2, Windows app) and the WCAG 2.2 AAA bar in `CLAUDE.md` (Compliance baseline). Where no source exists, the choice is marked "proposed" and listed under Open questions. The app has almost no custom visuals: it uses native system controls, which inherit system contrast, text size and motion settings (requirements.md, "Text scales with system text size", "honours system Increase Contrast and Reduce Motion").

Latency: the cue target is under 100 ms (answers.md Q10, supersedes 300 ms in requirements.md). Design response (answers.md Q20): the tone and the speech start together, on the same trigger. Speech uses pre-rendered clips of the fixed phrases, generated on the user's machine at first run (requirements.md, Packaging, "Speech assets are generated on the user's Mac"). Jacob assesses whether speech can also meet 100 ms. Until he confirms, the design promises the tone, not the speech, at 100 ms.

Brand (answers.md Q14): the app is native and unbranded, using system controls, fonts and colours.

## 1. Principles

1. Sound and words together. The short tone and the phrase start at the same moment (answers.md Q20; requirements.md M2).
2. Never claim what is not known. Disconnected means "unknown", never "unmuted" (R-0.4).
3. Quiet by default and private by default. Nothing plays until an output is chosen (P2).
4. Every state exists in text, tone and speech, so no channel is the only one (1.4.1, 1.3.3).
5. Brief phrases. The user hears them many times a day.

## 2. Menu bar item (Mac)

### Icon

A small template icon in the menu bar: a microphone outline. States are shown by shape as well as by label, so colour is never the only signal:

- Connected, all known microphones live: plain microphone.
- A microphone muted: microphone with a diagonal slash.
- Disconnected or unknown: microphone with a question mark badge.
- Output lost or not chosen: microphone with a small speaker-off badge.

Icons are monochrome template images so macOS applies contrast and dark mode (1.4.11, at least 3:1). Increase Contrast thickens strokes. No animation, so Reduce Motion needs no special case.

Decision (step 4c, proposed, Tim to confirm): the Mac build keeps system symbols for the status icon (mic.fill, mic.slash.fill, speaker.slash, mic.badge.ellipsis) instead of four custom shapes. Reason: system symbols are template images that follow contrast, dark mode, Increase Contrast and text size with no custom artwork to maintain, and each still differs by shape, so colour is not the only signal. The four states above stay as the meaning. Custom shapes remain an option for the Windows tray if no matching symbols exist. The image has no accessibility description of its own, because the button label already carries the state and a second one may be read twice (to spot check with VoiceOver).

### Accessible label

The icon's VoiceOver label changes with state and always starts with the app name, then the state straight away (requirements.md: "Vocaster Feedback, Host muted"). Labels are kept short; the longer explanation lives in the menu status line. Proposed set, most urgent first:

1. "AccessVocaster, no output."
2. "AccessVocaster, output lost."
3. "AccessVocaster, not connected."
4. "AccessVocaster, Host muted, Guest live."
5. "AccessVocaster, Host live, Guest live."
6. "AccessVocaster, paused." (silence for now)

Role: button with a menu. The label updates in place and is not spoken by itself; spoken changes come through the event pipeline (4.1.3, status without focus move).

### Menu contents, top to bottom

Opened with VoiceOver (Control+Option+M to reach the menu bar, then the item) or the global status hotkey (section 4). Every item has a visible text title. Disabled lines are real text items read by VoiceOver.

1. Status line (disabled text): for example "Host muted. Guest live. Selected: Host." When disconnected: "Vocaster not connected. Microphone state unknown." When no output: "No output chosen. Announcements are silent."
2. Speak status. Shortcut shown in the menu.
3. Separator.
4. Announcements submenu: check items, each with a text state: Mute, Gain, Microphone selection, Enhance, Auto Gain (experimental), Phantom power, Connection, Bluetooth, Reminder events. Checked items are announced by VoiceOver as "checked". At the very top, in this order: "Silence announcements for now" (check item, checked while silenced, the same name as the hotkey action in section 4, so it is also the way to undo silence from the menu), then Tones on and Speech on as separate check items (M2: tones off separately from speech), then a separator, then the event items. Revision 3 additions, accepted at the step 4c conformance review: the Silence item and the Phantom power item.
   - Phantom power: the item is a switch for the announcement only. Phantom power is a read-only report. The app reports the state the Vocaster gives (for example "Phantom power on") and never sets it; no control, menu item or hotkey changes it (R-0.1). Menu title "Phantom power", state in words ("checked" means the report is spoken). The Settings check box has the same name and sits beside Enhance and Auto Gain in group 3.
5. Reminder while muted (check item with the text "Reminder while muted: off" or "Reminder while muted: every 30 seconds"). The name differs from the "Muted reminder" group in Settings and from the "Muted reminder" item in the Announcements submenu, which is renamed "Reminder events" there, so no two controls share a name.
6. Output submenu: radio list of outputs by full name, with "No output (silent)". The Vocaster output carries the suffix "warning: speech may be heard on calls or recordings". Choosing it opens the confirmation dialog (section 6.3).
7. Test announcement. Plays only on the chosen output.
8. Separator.
9. Settings window. Shortcut Command+Comma.
10. Help.
11. About AccessVocaster (includes the independence statement).
12. Quit AccessVocaster. Shortcut Command+Q.

Keyboard in the menu: arrow keys, Return, Escape and type-to-select are system behaviour. No custom handling, no trap (2.1.1, 2.1.2).

## 3. Tray (Windows)

Same structure and wording. Differences:

- Notification area icon with the same four shapes. The accessible name equals the short label above and the tooltip carries the same text. JAWS may read a tooltip only on hover, not on focus (screen-reader-sim.md finding 10), so the design does not depend on it: the first line of the menu is the full status text, and Speak status gives it by speech. Verify with JAWS and Narrator before release. Reached by Windows+B, then arrows, then Enter or the Applications key for the menu.
- Menu uses standard Win32 or WinUI menu items. Mnemonics are underlined letters: Speak status (S), Announcements (A), Output (O), Settings (E), Help (H), Quit (Q).
- Quit is the last item. Closing the Settings window never quits the app.
- Windows is "experimental, VM-tested" until confirmed on a physical PC (requirements.md, Validation). That label appears in About and in the Windows Help page, not in the menu.

## 4. Keyboard shortcuts and hotkeys

Principles: no use of the screen-reader modifier keys (VoiceOver Control+Option; JAWS Insert and Caps Lock; NVDA Insert and Caps Lock; Narrator Caps Lock and Insert). Global hotkeys are off the system shortcut list. All are rebindable in Settings, with conflict detection, and all have a menu equivalent (2.1.1, 2.1.4 character-key shortcuts: none are single characters).

Global hotkeys are set by the user and are unset by default (answers.md Q23). The app ships with no global key combination, so none can collide with a screen reader or another app. The user records each one in Settings, group "Keyboard shortcuts".

| Action | Global hotkey |
|---|---|
| Speak status | Unset until the user records one |
| Reminder while muted, on or off | Unset until the user records one |
| Silence announcements for now | Unset until the user records one |

Open Settings uses the standard in-app shortcut, Command+Comma on Mac and Ctrl+Comma on Windows, only when the app is active. It is not global.

Rules:

- Hotkeys never touch the device. The app is read-only (R-0.1). No hotkey mutes or changes gain.
- "Silence for now" stops current speech and tones and suspends announcements until pressed again or until the user turns them back on from the menu. It speaks nothing when entering silence, and the icon label becomes "AccessVocaster, announcements paused". Pressing it again says "Announcements resumed".
- Hotkeys are global and need no extra Mac permission when registered with the system hotkey API (Jacob to confirm). If registration fails, the setting shows "Hotkey unavailable: used by another app" in text and in the status line of the Settings window.
- No hotkey is on by default. Until one is set, every action is still reachable from the menu.

## 5. Settings window

One window titled "AccessVocaster Settings", standard native window, opened from the menu. It is a single scrolling form with labelled group headings, not tabs, so a screen reader user meets everything in one linear order. It reflows at large text sizes and at a width of 320 points without horizontal scroll (1.4.10). All text uses system fonts and scales with system text size (1.4.4, 1.4.8). Text contrast is at least 7 to 1 and non-text 3 to 1, inherited from system colours (1.4.6, 1.4.11). Controls are at least 44 by 44 points when pointer use applies (2.5.5).

Window behaviour: first focus lands on the window heading, then the first control. This rule applies to every window the app opens (Settings, Welcome, Help), so a screen reader user always hears the title first. Tab and Shift+Tab move through controls in the order below. Escape or Command+W closes. There is no Save button: each change applies and persists at once, and changes are announced by the control's own VoiceOver value change (4.1.3). Focus ring is the system ring and is never removed (2.4.7, 2.4.13).

### Order of groups and controls

Heading level 2 for each group.

1. Group "Output"
   - Pop-up button "Announcement output", value is the output name or "No output (silent)".
   - Static text under it: "Announcements are silent until you choose an output." (shown only when none chosen).
   - Static text with the Vocaster warning when that output is selected. It is placed directly after the pop-up in focus order, before the test button. It is also set as the pop-up's accessibility description, so VoiceOver reads it with the pop-up value.
   - Button "Play test announcement".
   Focus order in this group: pop-up, warning text (when shown), test button.
2. Group "Voice and volume"
   - Pop-up "Voice", from installed system voices.
   - Button "Test voice".
   - Slider "Speech rate", value spoken as a percentage with step 5. Keyboard: arrows.
   - Slider "Speech volume" and slider "Tone volume", same behaviour. Volume sliders never exceed a safe cap (proposed, Jacob to set).
   - Check box "Play tones".
   - Check box "Speak announcements".
3. Group "What to announce"
   - Check boxes, each with its own label: Mute and unmute, Gain, Microphone selection, Enhance, Auto Gain (experimental), Phantom power (report only; the app never changes it), Connection, Bluetooth, Muted reminder.
   - Gain has two nested check boxes, Host gain and Guest gain, inside a group named "Gain announcements" (group role, so VoiceOver reads the group name on entry).
4. Group "Muted reminder"
   - Check box "Repeat a tone while muted", off by default.
   - Stepper with text field "Interval in seconds", range 5 to 120, default 30. Text field accepts typing, so no drag-only action (2.5.7).
   - Check boxes "Host" and "Guest" for per-microphone reminders.
5. Group "Keyboard shortcuts"
   - Each hotkey starts unset (Q23). For each action: label, recorder field, "Clear" button. The recorder has the role "Shortcut recorder" and its value is the combination in words, for example "Shortcut recorder, Control Shift Command S", or "none" when unset. Recorder keyboard behaviour: Tab and Shift+Tab always leave the field and are never recorded, so it is never a keyboard trap (2.1.2). Return or Space starts recording. While recording, pressing a valid combination sets it; Escape cancels and keeps the old value. A refused combination (no modifier, Control with Option, a duplicate) is explained in text and the old value stays. Global hotkeys are suspended while recording.
6. Group "Startup"
   - Check box "Launch at login". Its on or off state is the check box value only; there is no separate static text, so it is read once.
7. Group "About"
   - Static text: version, architecture, hardware matrix link, privacy notice link, independence statement.
   - Link buttons "Open help" and "Open privacy notice".

No time limits other than the user's reminder interval (2.2.3). No auto-closing messages.

## 6. Sound design

### 6.1 Constraints

- Every feedback tone is under 200 ms (M2). The repeating muted reminder may run up to 300 ms (Q15). Tone and speech start together (Q20).
- Mute and unmute differ by pitch pattern, not volume (M2).
- Pure sine tones with 5 ms fades, no clicks. Mono, centred. Sample rate 48 kHz, pre-rendered at build time and held in memory, so playback begins within the 100 ms target. Tones are original synthesised works with no third-party samples (provenance).
- All patterns differ in rhythm and pitch contour so they remain distinct for users with hearing loss in the highest range: frequencies stay between 300 and 1000 Hz.

### 6.2 Tone set

| Event | Pattern | Length |
|---|---|---|
| Muted | Two notes falling: 880 Hz then 587 Hz, 60 ms each | 120 ms |
| Unmuted | Two notes rising: 587 Hz then 880 Hz, 60 ms each | 120 ms |
| Muted reminder | Three equal pulses at 440 Hz, 40 ms with 60 ms gaps. Soft level, lower than mute tone | 220 ms (Tim allows the repeating reminder up to 300 ms, answers.md Q15; mute and unmute cues stay under 200 ms) |
| Gain change (settled) | One note, pitch follows gain: 500 Hz at minimum rising to 900 Hz at maximum across the dial range. Host uses a plain tone, Guest the same tone with a short second pulse | 80 ms (Guest 160 ms) |
| Microphone selected | Host: one 660 Hz note. Guest: two 660 Hz notes | 70 ms and 170 ms |
| Enhance on | Short rising pair 700 to 1000 Hz | 100 ms |
| Enhance off | Short falling pair 1000 to 700 Hz | 100 ms |
| Auto Gain start | Single low 350 Hz note | 100 ms |
| Auto Gain result | Rising triple, 500, 650, 800 Hz | 150 ms |
| Vocaster connected | Rising fourth 400 to 533 Hz, then a held 533 Hz | 180 ms |
| Vocaster disconnected | Falling fourth 533 to 400 Hz then 300 Hz | 180 ms |
| Output resumed | Rising pair 500 to 750 Hz | 100 ms |

Output lost cannot play a tone on the lost output (it is gone). It is shown in text (menu bar label, status line) and, if the system allows, by a system notification. Nothing is played on the default output (P2).

Priority and queue rules (from M1, G1):

- Mute and unmute never drop and always play on the last state read. Rapid toggles collapse into the final state only: the last tone plays and the last phrase is spoken once.
- Gain waits 180 ms after the dial settles, then plays once. Newer gain events replace older ones. Gain never delays or cancels a mute tone.
- Reminder tones are suspended while any announcement is playing and resume on the next interval.
- A mute event interrupts any speech in progress except another mute phrase; then speaks the newer phrase.

### 6.3 Dial feedback while turning

While a gain dial turns, the app is silent until it settles (180 ms), then plays the gain tone and speaks the value. This avoids a stream of beeps (requirements.md G1).

## 7. Spoken phrase wording

Phrases are short, plain, one fact each, spoken in the user's chosen voice. Placeholders in braces. Every phrase, including each gain value from 0 to 70 decibels for each microphone, is a whole pre-rendered clip (for the latency target and natural speech). Gain phrases are never assembled from number clips (architecture.md section 5). Check the gain range against the capability table.

| Event | Phrase |
|---|---|
| Mute | "Host muted." / "Guest muted." |
| Unmute | "Host live." / "Guest live." |
| Reminder, spoken variant (optional, off) | "Host is still muted." |
| Gain | "Host gain {n} decibels." / "Guest gain {n} decibels." |
| Selection | "Host selected." / "Guest selected." |
| Enhance | "Host Enhance is on." / "Guest Enhance is off." |
| Auto Gain start | "Auto Gain started." |
| Auto Gain result | Wording held until verified on hardware (requirements.md A1). Interim: "Auto Gain finished." Help marks the feature experimental. |
| Connected | "Vocaster connected. Host muted. Guest live." |
| Disconnected | "Vocaster disconnected. Microphone state unknown." |
| Hub holds the device | "Vocaster Hub is using the device. Trying again." (spoken once, then every five minutes at most) |
| Reader restarted | "Reader restarted." |
| Output resumed | "Announcements resumed." |
| Silence on | (no speech) |
| Silence off | "Announcements resumed." |
| Status | "Vocaster connected. Host muted, gain 24 decibels. Guest live, gain 18 decibels. Host selected." |
| Status, disconnected | "Vocaster not connected. Microphone state unknown." (fixed by T1) |
| Test | "This is a test announcement." |
| Untested firmware notice (once per firmware, then not repeated) | "This Vocaster firmware, {version}, has not been tested with AccessVocaster. Only checked controls will be announced." |

The firmware wording is "tested" or "untested", never "supported" or "locked" (answers.md Q27, Q28). Help lists the tested firmware versions.

"Live" is used for unmuted because it is shorter and never mistaken for "muted" (the words differ in their first sounds). The word "unmuted" is avoided: it differs from "muted" by one quiet syllable and is the likeliest mishearing. Tim has chosen "live" (answers.md Q16).

Test plan for "live" (screen-reader-sim.md finding 3 warns of "lived" or a mishearing): before release, play "Host live." and "Guest live." in the default VoiceOver voices on Mac and the Windows voices used with JAWS and Narrator, at the user's usual speech rates, including fast. Listeners record whether each phrase is heard as "live" (the short "i" in "give", meaning active) and never as "lived" or "leave". Test also with Tim's chosen voice. If any real voice mispronounces or is misheard, fall back to "Host unmuted." with a short pause before "unmuted" (about 150 ms, built into the pre-rendered clip), and keep "muted" without a pause. Revisit the choice if Tim mishears it in use.

Rules: mic name always comes first so the user knows the subject; no jargon; no units other than decibels; numbers spoken as whole numbers or one decimal; no spoken "paired" or "connected" for Bluetooth (R-0.5 and Honest limits).

## 8. First run

Sequence, all keyboard accessible:

1. App starts as a menu bar item only. No window opens and no sound plays, because no output is chosen.
2. The icon label reads "AccessVocaster, no output chosen. Announcements are silent." The menu status line says the same.
3. First launch shows a single welcome window titled "Welcome to AccessVocaster", with heading, three short paragraphs and two buttons. Focus lands on the heading, then:
   - Paragraph 1: "AccessVocaster tells you what your Vocaster Two just did, by speech and tones. It only reads the device. It never changes it."
   - Paragraph 2: "To start, choose where announcements play. Pick headphones or speakers, not the Vocaster output, so callers do not hear them."
   - Paragraph 3: "The app is independent and is not made or endorsed by Focusrite."
   - Button "Choose output" (default button, opens Settings at the Output group).
   - Button "Close" (Escape).
4. The welcome window appears once. Help reopens it.
5. While the output is not chosen, changes are shown in the menu status line only, never spoken.
6. After an output is chosen, the app plays the test announcement and then says "Ready."

### Confirmation for the Vocaster output

A modal sheet titled "Use the Vocaster output?" with text: "Announcements sent here may be heard by people on your call or in your recording." Buttons: "Use Vocaster output" and "Cancel", Cancel is the default button and Escape. The sheet is announced by VoiceOver as a dialog and focus returns to the pop-up on close.

## 9. Error and edge states

| State | Icon and label | Menu status line | Sound and speech | Recovery |
|---|---|---|---|---|
| Device missing at start | Question badge, "Vocaster not connected. Microphone state unknown." | Same | Disconnected tone and phrase once, if output chosen | Automatic retry on plug in; announces "Vocaster connected" |
| Device unplugged | Same | Same | Disconnected tone and phrase once | Same |
| Untested firmware | Normal connected icon; label adds "Firmware {version} untested." | "Firmware {version} has not been tested. Only checked controls are announced." | Untested firmware notice once per firmware version (persisted, so not repeated after restart); then only validated controls are announced | None needed; Help lists tested firmware (Q27, Q28, R-0.3) |
| Unknown device (not a Vocaster Two) | Question badge, "Vocaster not connected. Microphone state unknown." | Same | Nothing spoken | Help explains supported devices |
| Hub holds the device | Question badge, "Vocaster Hub is using the device." | Same plus "Close Hub to let AccessVocaster read." | Phrase once then retry quietly | Automatic retry; never forced |
| Output lost | Speaker-off badge | "Output lost: {name}. Announcements stopped." | Nothing played anywhere | On return, resumes and plays output-resumed tone and phrase |
| Output never chosen | Speaker-off badge | "No output chosen." | Silent | Settings |
| Reader crash or hang | No change in label | "Reader restarted." | One phrase | Automatic restart |
| Sleep and wake | Label refreshed on wake | Same | Quiet on wake; speak only if the state changed | Automatic |
| Hotkey conflict | n/a | Shown in Settings | None | Rebind |

Rules: each condition is spoken once, then not repeated until it changes. Errors in windows are text in the window, with an alert role so they are announced without moving focus (4.1.3). Error text names the problem, the effect and the next step in plain words (3.3.1, 3.3.3). Reminders stop on disconnect, output loss and quit (requirements.md M3).

## 10. WCAG 2.2 AAA mapping

- 1.4.1, 1.3.3: icon has shape, label, tone and speech. No colour-only meaning.
- 1.4.6: native colours, 7 to 1 for text. 1.4.11: 3 to 1 for icons and focus.
- 1.4.4, 1.4.8, 1.4.10: system text size, reflow, no horizontal scroll.
- 2.1.1, 2.1.2, 2.1.4: full keyboard, no trap, no single-key shortcuts.
- 2.2.3: only user-set intervals.
- 2.3.3: no motion.
- 2.4.3, 2.4.7, 2.4.13: linear order, system focus ring.
- 2.5.5, 2.5.7: large targets, typed alternative to any drag.
- 3.3.1, 3.3.3: errors described with a fix.
- 3.1.5: Help written at lower secondary level.
- 4.1.2, 4.1.3: names, roles, values, status without focus move.
- Not applicable: audio-only and video criteria (1.2.x) because the app has no recorded media; 2.5.x pointer gestures beyond 2.5.5 and 2.5.7 because the UI uses standard controls only.

## 11. Screen reader notes

- VoiceOver: the menu bar item reads as "AccessVocaster, {state}, menu button". Menu items read their text and "checked" state. Settings groups read as headings; use the heading rotor to jump.
- JAWS and Narrator on Windows: the tray tooltip is the accessible name. Menu items expose their mnemonic. Settings control names match the Mac labels word for word, so help and instructions carry across.
- The app's own speech uses system voices and a chosen output, so it does not collide with the screen reader on the user's default output. Users who prefer to route through their screen reader can choose that output.
- Risk: announcements by the app and by the screen reader on the same output can overlap. Proposed mitigation: a short guard (100 ms) after screen reader speech is not possible to detect, so this is left as user routing advice in Help.

## 12. Open questions

Resolved by Tim: native and unbranded (Q14); reminder up to 300 ms (Q15); "live" (Q16); tone and speech together (Q20); hotkeys user-set and unset by default (Q23, so no default modifier clash on Windows).

Still open:

- Product name: "AccessVocaster" in this design, "Vocaster Feedback" in the prototype and requirements. Which is final?
- Real-voice test result for "live" (section 7).

## 13. Recommendations to Sonja

- Dispatch contrast-master only if a custom icon palette is added; today the icons are monochrome templates, so not needed.
- Dispatch screen-reader-lab on the Settings window order and the menu labels before Sean builds the UI.
- Jacob to assess: speech under 100 ms, pre-rendered clip feasibility, hotkey permission on Mac, safe volume cap.
