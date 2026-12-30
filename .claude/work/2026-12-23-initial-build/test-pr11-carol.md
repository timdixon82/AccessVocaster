# Test report: pull request 11, step 4c (Carol)

Commit tested: c896dcf (branch feature/step-4c-settings). Own worktree, removed after. No USB hardware touched, old app untouched.

## Verdict: pass, with three small notes (superseded by the final verdict at the end)

## Automated results

- cargo test --locked: all suites pass, no failures.
- cargo fmt --check: clean.
- cargo clippy --all-targets with warnings denied: clean.
- sh macos/build.sh test: "All Swift tests passed". One compiler warning: Accessible.swift line 31 uses the deprecated accessibilityAttributeValue to set heading level (AXHeadingLevel). Works, but deprecated.
- check-rust-rules, check-swift-audio-rules and both of their self-test scripts: pass.
- check-no-audio-files: needs a folder argument. With no argument it fails by design; with macos as the argument it passes. Not a defect, but confirm CI passes an argument.

## Coverage judgement (against step4-brief section 5.2)

- Settings validation: covered. Rate step of five, interval below 5 and above 120, volume above 100, all refused with the old value kept. Core tests plus Swift tests.
- Corrupt and unknown-version file: covered. Falls back to defaults, one line of text, no crash.
- Migration once, old key deleted: covered. Copies the old output once, a second run does nothing, an existing core value is not overwritten, the stale key is deleted, and a source check asserts no code writes UserDefaults.
- Hotkey logic: covered. Unset by default, Control plus Option refused (also with Command), plain key and Shift alone refused, duplicate across actions refused in the core and in the window, key code zero survives, registration refusal shows "Hotkey unavailable: used by another app" in the menu, field and status line, global hotkeys off while the recorder listens, Escape cancels, Tab is never recorded.
- Login item: covered behind a fake. Off by default, never touched unless the box is used, requires-approval shown as the value with a mixed state and the System Settings route in text, failure is text. Real API is manual (below).
- First run: partly covered. Welcome text, buttons, default and Escape keys are tested. The "seen once" flag and the test announcement then "Ready." are in main.swift and not unit tested (gap, see note 2).
- Reminder interval: covered, including the typed value of 4 refused with a message.
- Per-event toggles: covered, nine keys, each unique, apply at once.
- Voice and rate: covered, including cache rebuild on change and the cache key.
- Reminder per microphone: the window checkbox turns on both microphones, and the Host and Guest boxes exist. Per-microphone independence is only lightly tested.

## VoiceOver sense, by code reading

Matches design.md section 2 and section 5, and screen-reader-sim findings 2, 4, 5, 6, 7, 8:

- Menu order is exactly design: status line, Speak status, separator, Announcements, Reminder while muted, Output, Test announcement, separator, Settings, Help, About, Quit. The submenu names "Reminder events" and "Reminder while muted" differ.
- Settings: seven groups in order, each a level 2 heading; focus order list matches design; every control has a label and no two labels match; Gain announcements is a group role; Launch at login has no extra static text, value is on, off or requires approval; recorder has role description "shortcut recorder" and value in words or "none"; the Vocaster warning is the pop-up's help text.
- Labels start with the app name then the state.

Notes:

1. Status item image sets an accessibilityDescription equal to the button label, and the button label is set too. It may be read twice. Spot check with VoiceOver; if so, drop the image description.
2. design.md section 8 says Help reopens the welcome window. Help opens the help window only. Minor deviation. The first-run test announcement then "Ready." has no automated test. Suggested follow-up for Sean.
3. The icon uses SF Symbols (mic.fill, mic.slash.fill, speaker.slash, mic.badge.ellipsis), not custom four shapes. Option alone or Control alone is accepted as a hotkey modifier, which satisfies 2.1.4 but Option plus a letter can clash with typed characters. Both are judgement calls for Tim.

No Tier 2 triggers found: no personal data, sign-in, payments, secrets or CI permission changes. No accessibility specialist dispatch needed. Visual pass not run: native app, no HTML or CSS.

<!-- TASK -->
- [ ] Add a test for the first-run "seen once" flag and the "Ready." announcement after first output choice; decide whether Help should reopen the welcome window `priority:low` `owner:sean` `from:carol-pr11`
<!-- /TASK -->

---

# Content for docs/evidence/settings-test-guide.md (superseded: see settings-test-guide.md)


Keyboard only. VoiceOver on. Every step is safe to stop after. Nothing here touches the Vocaster.

## Step 1. Start the app

Open the AccessVocaster build. Expected: no window at first sound; the Welcome window opens once. VoiceOver reads the title "Welcome to AccessVocaster", then three short paragraphs. Report anything read twice.

## Step 2. Welcome buttons

Press Tab. Expected: "Choose output" then "Close". Press Escape to close. Safe to stop.

## Step 3. Reach the menu bar item

Press Control Option M. Move to the AccessVocaster item. Expected label: "AccessVocaster, no output" or similar, name first, then the state, read once. Report if it is read twice.

## Step 4. Walk the menu

Open the item and press Down Arrow through the menu. Choose Help to confirm it opens the Welcome window. Expected order: status line, Speak status, Announcements, Reminder while muted, Output, Test announcement, Settings, Help, About, Quit. Each is read with its state first. Press Escape to close.

## Step 5. Open Settings

Press Command Comma. Expected: Settings opens. (Open help in Settings opens the Help window; Help in the menu bar menu opens Welcome.) Press Tab through it. Expected order: Announcement output, Play test announcement, Voice, Test voice, Speech rate, Speech volume, Tone volume, Play tones, Speak announcements, the event check boxes, Gain announcements group with Host gain and Guest gain, reminder controls, the three shortcut recorders each followed by Clear, Launch at login, Open help, Open privacy notice. Each control should say its role and value once.

## Step 6. Choose an output

Choose Speakers or headphones, not the Vocaster. Expected: a test announcement, then "Ready." Both play only for the first output you choose after first launch. Do not choose the Vocaster output unless you want to see the confirmation sheet "Use the Vocaster output?": Cancel is the default and Escape cancels.

## Step 7. Voice, rate and volume

Press Test voice. Use arrow keys on Speech rate. Expected value read as a percentage, such as "105 percent", moving in steps of five. Volume sliders stop at 100.

## Step 8. Reminder interval

Go to Interval in seconds and type 4, then Tab. Expected: the value stays and the window says "The interval was not changed. Use a whole number from 5 to 120." Type 45 and Tab. It applies. The menu then reads "Reminder while muted: every 45 seconds" only if the reminder box is ticked.

## Step 9. Set a hotkey

Focus the Speak status shortcut field. Expected: "Speak status shortcut, shortcut recorder, none". Press Return or Space to start recording. Expected value while recording: the recording words. Press Control Shift Command S. Expected value: "Control Shift Command S". Tab always leaves the recorder, also while recording, and is never recorded. Safe to stop.

## Step 10. Refused hotkeys

On the next recorder press the letter A alone. Expected: text says it needs a modifier and the value stays "none". Press Control Option A. Expected: text says Control and Option together are the VoiceOver keys. Press Escape while recording to cancel. Press Tab and Shift Tab while recording: focus moves on and nothing is recorded.

## Step 11. Use the hotkey

Close Settings. Switch to another app. Press Control Shift Command S. Expected: the status is spoken on your chosen output. No permission prompt should appear. If one appears, stop and report it.

## Step 12. Clear and collision

Back in Settings, press Clear next to the shortcut. Expected value "none". Set the same combination on two actions. Expected: the second is refused with text.

## Step 13. Launch at login

Tick Launch at login. Expected: value "on", or, with approval pending, the box stays on and its value reads "requires approval"; the help text says to open System Settings, choose General, then Login Items. There is no mixed state. To confirm: log out and in, and check the app starts. Untick it afterwards. Safe to stop.

## Step 14. Restart check

Quit and reopen. Expected: output, voice, rate, volumes and the shortcut are still set, and no Welcome window opens (the seen flag is stored). An output chosen in the old version is carried over once.

## What to report

Anything read twice, read out of order, or read without a value.

---

# Re-test at 47aa816

## Final verdict: pass

All earlier notes are closed.

- cargo test --locked, cargo fmt --check, cargo clippy (warnings denied): clean.
- sh macos/build.sh test: "All Swift tests passed". The deprecation warning is gone.
- check-rust-rules, check-swift-audio-rules, both self-tests, check-no-audio-files macos: exit 0.
- Note 1 (double read): the status item image now has no accessibility description. Closed.
- Note 2 (Help, first run): menu Help opens Welcome; Open help in Settings opens the Help window. Step4cTests.swift now tests the seen-once flag, the first output playing the test announcement once, "Ready." once when that announcement finishes, and no repeat on a second launch. Closed.
- Migration order: tests cover launch-time read of the old key, core value wins, copy once, old key deleted, kept if the core refuses. Closed.
- Recorder: tests cover Tab and Shift Tab passing through while recording, Return and Space starting, Escape, role words, hotkeys off while recording. Closed.
- Login item: requires approval is shown as the value, box on, no mixed state, route in help text. Closed.
- Note 3 (SF Symbols icon, Option or Control alone as a modifier) remains a judgement call for Tim, not a defect.

Settings guide updated and saved to settings-test-guide.md in this folder, for committing to docs/evidence/settings-test-guide.md. Not committed or merged. My worktree is removed. No USB hardware touched.
