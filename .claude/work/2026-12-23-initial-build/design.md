# Design: AccessVocaster

Status: draft for Tim's review, Jacob and Sean. Tier 2. Date: 2026-12-23. Author: Simon.
Mockup mode: D (no mockup). Everything is described in text.

## Design basis and brand note

`docs/brand.md` does not exist in this repository. Brand and visual choices below therefore cite `requirements.md` (the Accessibility, Mac section, and Part 2, Windows app) and the WCAG 2.2 AAA bar in `CLAUDE.md` (Compliance baseline). Where no source exists, the choice is marked "proposed" and listed under Open questions. The app has almost no custom visuals: it uses native system controls, which inherit system contrast, text size and motion settings (requirements.md, "Text scales with system text size", "honours system Increase Contrast and Reduce Motion").

Latency: the cue target is under 100 ms (answers.md Q10, supersedes 300 ms in requirements.md). Design response: the tone is the guaranteed under-100 ms cue and starts first. Speech uses pre-rendered clips of the fixed phrases, generated on the user's machine at first run (requirements.md, Packaging, "Speech assets are generated on the user's Mac"). Jacob assesses whether speech can also meet 100 ms. Until he confirms, the design promises the tone, not the speech, at 100 ms.

## 1. Principles

1. Sound first, words second. A short tone arrives immediately and the phrase follows (requirements.md M2: tone plays before or with speech).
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

### Accessible label

The icon's VoiceOver label changes with state and always starts with the app name (requirements.md: "Vocaster Feedback, Host muted"). Proposed set, most urgent first:

1. "AccessVocaster, no output chosen. Announcements are silent."
2. "AccessVocaster, output lost. Announcements stopped."
3. "AccessVocaster, Vocaster not connected. Microphone state unknown."
4. "AccessVocaster, Host muted, Guest live."
5. "AccessVocaster, Host live, Guest live."

Role: button with a menu. The label updates in place and is not spoken by itself; spoken changes come through the event pipeline (4.1.3, status without focus move).

### Menu contents, top to bottom

Opened with VoiceOver (Control+Option+M to reach the menu bar, then the item) or the global status hotkey (section 4). Every item has a visible text title. Disabled lines are real text items read by VoiceOver.

1. Status line (disabled text): for example "Host muted. Guest live. Selected: Host." When disconnected: "Vocaster not connected. Microphone state unknown." When no output: "No output chosen. Announcements are silent."
2. Speak status. Shortcut shown in the menu.
3. Separator.
4. Announcements submenu: check items, each with a text state: Mute, Gain, Microphone selection, Enhance, Auto Gain (experimental), Connection, Bluetooth, Muted reminder. Checked items are announced by VoiceOver as "checked". Tones on and Speech on sit at the top of the same submenu as separate check items (M2: tones off separately from speech).
5. Mute reminder (check item with the text "Muted reminder: off" or "Muted reminder: every 30 seconds").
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

- Notification area icon with the same four shapes. The tooltip text equals the accessible label above. Reached by Windows+B, then arrows, then Enter or the Applications key for the menu.
- Menu uses standard Win32 or WinUI menu items. Mnemonics are underlined letters: Speak status (S), Announcements (A), Output (O), Settings (E), Help (H), Quit (Q).
- Quit is the last item. Closing the Settings window never quits the app.
- Windows is "experimental, VM-tested" until confirmed on a physical PC (requirements.md, Validation). That label appears in About and in the Windows Help page, not in the menu.

## 4. Keyboard shortcuts and hotkeys

Principles: no use of the screen-reader modifier keys (VoiceOver Control+Option; JAWS Insert and Caps Lock; NVDA Insert and Caps Lock; Narrator Caps Lock and Insert). Global hotkeys are off the system shortcut list. All are rebindable in Settings, with conflict detection, and all have a menu equivalent (2.1.1, 2.1.4 character-key shortcuts: none are single characters).

| Action | Mac default | Windows default |
|---|---|---|
| Speak status | Control+Shift+Command+S | Ctrl+Alt+Shift+S |
| Mute or unmute reminder toggle | Control+Shift+Command+R | Ctrl+Alt+Shift+R |
| Silence announcements for now (panic) | Control+Shift+Command+Period | Ctrl+Alt+Shift+Period |
| Open Settings | Command+Comma (when app is active) | Ctrl+Comma (when app is active) |

Rules:

- Hotkeys never touch the device. The app is read-only (R-0.1). No hotkey mutes or changes gain.
- "Silence for now" stops current speech and tones and suspends announcements until pressed again or until the user turns them back on from the menu. It speaks nothing when entering silence, and the icon label becomes "AccessVocaster, announcements paused". Pressing it again says "Announcements resumed".
- Hotkeys are global and need no extra Mac permission when registered with the system hotkey API (Jacob to confirm). If registration fails, the setting shows "Hotkey unavailable: used by another app" in text and in the status line of the Settings window.
- Hotkeys are on by default for Speak status only. The other two are unset until the user records them, to avoid surprise collisions.

## 5. Settings window

One window titled "AccessVocaster Settings", standard native window, opened from the menu. It is a single scrolling form with labelled group headings, not tabs, so a screen reader user meets everything in one linear order. It reflows at large text sizes and at a width of 320 points without horizontal scroll (1.4.10). All text uses system fonts and scales with system text size (1.4.4, 1.4.8). Text contrast is at least 7 to 1 and non-text 3 to 1, inherited from system colours (1.4.6, 1.4.11). Controls are at least 44 by 44 points when pointer use applies (2.5.5).

Window behaviour: first focus lands on the window heading, then the first control. Tab and Shift+Tab move through controls in the order below. Escape or Command+W closes. There is no Save button: each change applies and persists at once, and changes are announced by the control's own VoiceOver value change (4.1.3). Focus ring is the system ring and is never removed (2.4.7, 2.4.13).

### Order of groups and controls

Heading level 2 for each group.

1. Group "Output"
   - Pop-up button "Announcement output", value is the output name or "No output (silent)".
   - Static text under it: "Announcements are silent until you choose an output." (shown only when none chosen).
   - Button "Play test announcement".
   - Static text with the Vocaster warning when that output is selected.
2. Group "Voice and volume"
   - Pop-up "Voice", from installed system voices.
   - Button "Test voice".
   - Slider "Speech rate", value spoken as a percentage with step 5. Keyboard: arrows.
   - Slider "Speech volume" and slider "Tone volume", same behaviour. Volume sliders never exceed a safe cap (proposed, Jacob to set).
   - Check box "Play tones".
   - Check box "Speak announcements".
3. Group "What to announce"
   - Check boxes, each with its own label: Mute and unmute, Gain, Microphone selection, Enhance, Auto Gain (experimental), Connection, Bluetooth, Muted reminder.
   - Gain has two nested check boxes: Host gain, Guest gain.
4. Group "Muted reminder"
   - Check box "Repeat a tone while muted", off by default.
   - Stepper with text field "Interval in seconds", range 5 to 120, default 30. Text field accepts typing, so no drag-only action (2.5.7).
   - Check boxes "Host" and "Guest" for per-microphone reminders.
5. Group "Keyboard shortcuts"
   - For each action: label, recorder field showing the current combination in words, "Clear" button. Record by focusing the field and pressing the combination; Escape cancels recording.
6. Group "Startup"
   - Check box "Launch at login". Static text beside it states "Launch at login: off" or "on".
7. Group "About"
   - Static text: version, architecture, hardware matrix link, privacy notice link, independence statement.
   - Link buttons "Open help" and "Open privacy notice".

No time limits other than the user's reminder interval (2.2.3). No auto-closing messages.

## 6. Sound design

### 6.1 Constraints

- Every tone is 200 ms or shorter (M2). Proposed lengths are well under that.
- Mute and unmute differ by pitch pattern, not volume (M2).
- Pure sine tones with 5 ms fades, no clicks. Mono, centred. Sample rate 48 kHz, pre-rendered at build time and held in memory, so playback begins within the 100 ms target. Tones are original synthesised works with no third-party samples (provenance).
- All patterns differ in rhythm and pitch contour so they remain distinct for users with hearing loss in the highest range: frequencies stay between 300 and 1000 Hz.

### 6.2 Tone set

| Event | Pattern | Length |
|---|---|---|
| Muted | Two notes falling: 880 Hz then 587 Hz, 60 ms each | 120 ms |
| Unmuted | Two notes rising: 587 Hz then 880 Hz, 60 ms each | 120 ms |
| Muted reminder | Three equal pulses at 440 Hz, 40 ms with 60 ms gaps. Soft level, lower than mute tone | 220 ms (the one allowed exception is the reminder, which is not a feedback cue under M2; Jacob and Tim to confirm) |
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

Phrases are short, plain, one fact each, spoken in the user's chosen voice. Placeholders in braces. Fixed phrases are pre-rendered clips (for the latency target); gain values are assembled from number clips, which Jacob validates for naturalness.

| Event | Phrase |
|---|---|
| Mute | "Host muted." / "Guest muted." |
| Unmute | "Host live." / "Guest live." |
| Reminder, spoken variant (optional, off) | "Host is still muted." |
| Gain | "Host gain {n} decibels." / "Guest gain {n} decibels." |
| Selection | "Host selected." / "Guest selected." |
| Enhance | "Host Enhance on." / "Guest Enhance off." |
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

"Live" is used for unmuted because it is shorter and never mistaken for "muted" (the words differ in their first sounds). The word "unmuted" is avoided: it differs from "muted" by one quiet syllable and is the likeliest mishearing. Proposed, Tim to confirm.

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
| Unknown firmware or device | Question badge, "Unsupported Vocaster. Reading is switched off." | Same | One phrase "Unsupported Vocaster. Reading is switched off." | None; Help links to matrix (R-0.3) |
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

- No `docs/brand.md` exists. Is there a brand file for AccessVocaster, or should the app stay native and unbranded? (Simon recommends native and unbranded.)
- Product name: "AccessVocaster" in this design, "Vocaster Feedback" in the prototype and requirements. Which is final?
- Is the 220 ms reminder tone acceptable, or must it also stay within 200 ms? (Simon recommends allowing 220 ms; shorten to 200 if Tim prefers.)
- Is "live" acceptable instead of "unmuted"?
- Which default modifiers for hotkeys on Windows if Ctrl+Alt+Shift clashes with Tim's JAWS setup?

## 13. Recommendations to Sonja

- Dispatch contrast-master only if a custom icon palette is added; today the icons are monochrome templates, so not needed.
- Dispatch screen-reader-lab on the Settings window order and the menu labels before Sean builds the UI.
- Jacob to assess: speech under 100 ms, pre-rendered clip feasibility, hotkey permission on Mac, safe volume cap.
