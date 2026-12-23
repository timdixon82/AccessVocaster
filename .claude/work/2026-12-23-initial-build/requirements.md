# Requirements: AccessVocaster

Status: draft for Simon, Jacob and Jed. Tier 2. Date: 2026-12-23.

## Bottom line

AccessVocaster is a read-only, accessible companion for the Focusrite Vocaster Two. It tells a blind or low-vision user by speech and tones what the hardware just did. Mac comes first. Windows follows and ships only if coexistence with the Focusrite driver is proven.

## Scope and rules

- R-0.1 The device reader never writes a device setting, never detaches or replaces a driver, and never opens the audio streaming interfaces.
- R-0.2 The app never records, stores or sends audio, and makes no network calls.
- R-0.3 Unknown firmware or an unknown device fails closed: the app says so and reads nothing.
- R-0.4 Disconnected or unreadable always means "unknown", never "unmuted".
- R-0.5 Only hardware-confirmed controls are announced. Unverified fields are not announced or claimed.

## Part 1: Mac app

### Mute and unmute

Story M1. As a Vocaster user who cannot see the device, I want speech when the Host or Guest microphone is muted or unmuted, so that I know whether people can hear me.

- [ ] Each physical mute change is announced with the microphone name and the new state, for example "Host muted".
- [ ] The state spoken matches the state read from the device after the change.
- [ ] Ten mute toggles in ten seconds produce a correct final announcement and no stale announcement after the last toggle.
- [ ] A mute event is never dropped because a gain or other lower-priority event is playing.
- [ ] Speech for a mute event starts within a target set by Jacob (draft target: under 300 ms after the register change is read). Measured and logged in the test suite.

Story M2. As the same user, I want a distinct short tone for mute and for unmute, so that I get feedback faster than speech.

- [ ] Mute and unmute tones differ in pitch pattern, not only in volume.
- [ ] Each tone is 200 ms or shorter.
- [ ] The tone plays before or with the speech and does not delay it.
- [ ] Tones can be turned off separately from speech.

Story M3. As the same user, I want an optional repeating tone while a microphone is muted, so that I do not talk into a muted microphone.

- [ ] The repeating tone is off by default and is enabled in settings.
- [ ] The interval is adjustable (draft range 5 to 120 seconds, default 30).
- [ ] It plays only while the selected or chosen microphone is known to be muted.
- [ ] Unmute, disconnect, output loss and quit stop it at once.
- [ ] It can be set per microphone.

### Gain

Story G1. As a user, I want Host and Guest gain announced, so that I can set levels by ear.

- [ ] Gain is announced in dB for the correct microphone.
- [ ] While a dial is turning, announcements wait until it settles (draft 180 ms) and only the final value is spoken once.
- [ ] No backlog builds from fast dial movement.
- [ ] Gain announcements can be turned off per microphone.

### Microphone selection, Enhance and Auto Gain

Story S1. As a user, I want to hear which microphone the front panel selects, so that I know which input I am adjusting.

- [ ] Codes confirmed on hardware (0 is Host, 1 is Guest) are spoken by name. Other codes are not spoken as names.
- [ ] Selection announcements can be turned off.

Story E1. As a user, I want Enhance on or off announced separately for Host and Guest.

- [ ] Each physical Enhance change is announced with the microphone name and state.
- [ ] Enhance announcements can be turned off.

Story A1. As a user, I want Auto Gain start and result announced.

- [ ] The announcement covers the confirmed fields only (active flag and result).
- [ ] Wording for results is verified on hardware before release; until then the feature is marked experimental in help.
- [ ] Auto Gain announcements can be turned off.
- [ ] The app never starts Auto Gain itself.

### Status on demand

Story T1. As a user, I want to hear the full current state at any time.

- [ ] A menu item and a keyboard shortcut speak: connection, mute state and gain for both microphones, and selected microphone.
- [ ] It works without bringing a window to the front.
- [ ] When disconnected it says "Vocaster not connected. Microphone state unknown."

### Settings

Story P1. As a user, I want to control how and where announcements play.

- [ ] Voice choice from installed system voices, with a test button.
- [ ] Speech rate, adjustable and persisted.
- [ ] A toggle for each event class: mute, gain, selection, Enhance, Auto Gain, connection, Bluetooth, reminder.
- [ ] Volume of tones and speech.
- [ ] Settings persist across restarts.
- [ ] Settings are reachable by keyboard and VoiceOver from the menu bar item and a settings window.

Story P2. As a user, I want a safe output selection, so that my private announcements never enter a call or recording.

- [ ] First launch is silent until an output is chosen. The app says so in the menu.
- [ ] The list names outputs in full text. The Vocaster output carries a warning that speech may be heard by call or recording software.
- [ ] Choosing the Vocaster output needs a confirmation step.
- [ ] If the chosen output disappears, announcements stop. The app never falls back to the default output.
- [ ] When the output returns it resumes without a restart, and says it has resumed.
- [ ] A test announcement plays only on the chosen output.

Story P3. As a user, I want the app to start at login only if I ask.

- [ ] Launch at login is off by default.
- [ ] Turning it on and off works from settings and uses the system login-item mechanism.
- [ ] The state is shown in text, for example "Launch at login: on".

### Reconnect and output loss

Story C1. As a user, I want clear feedback when the device or output goes away and returns.

- [ ] Unplugging the Vocaster announces "Vocaster disconnected" once and sets the icon label to disconnected.
- [ ] Reconnecting announces "Vocaster connected" and the current mute state once.
- [ ] Ten rapid unplug and replug cycles end in a correct state, with no crash, no duplicate readers and no leaked USB claim.
- [ ] A reader crash or hang is detected and restarted automatically, and announced once.
- [ ] If Vocaster Hub holds the control interface, the app says so in plain words and retries, without forcing it.
- [ ] A 24-hour soak test shows no growth in memory or handles beyond a limit Jacob sets.
- [ ] Sleep and wake leave the app in a correct state.

### Packaging

Story K1. As a user, I want to install the app without developer tools.

- [ ] The app bundle is relocatable: no Homebrew path, no external Python, no external libusb.
- [ ] It runs on a clean Mac with no developer tools, tested on a clean VM or spare machine.
- [ ] Architecture is stated honestly (arm64, x86_64 or universal) in the file name and help.
- [ ] Speech assets are generated on the user's Mac at first run or in settings, never shipped from Apple voices (see provenance.md).
- [ ] Signing and notarisation are added only with Tim's credentials and approval. Until then the README explains how to open an unsigned app.

### Accessibility, Mac (WCAG 2.2 AAA where it applies to menus and windows)

WCAG is written for web content. The criteria below are applied to native menus and windows by analogy. Carol states in her checklist which criteria are applicable, and which are not applicable and why.

- [ ] Every control has an accessible name, role and value that VoiceOver speaks correctly (4.1.2).
- [ ] Everything is operable by keyboard alone, with no keyboard trap (2.1.1, 2.1.3, 2.1.2).
- [ ] Focus order is logical and focus is visible (2.4.3, 2.4.7, 2.4.13).
- [ ] No information is conveyed by colour or sound alone. Status is also in text (1.4.1, 1.3.3).
- [ ] Text contrast is at least 7:1 and non-text contrast at least 3:1 in windows and icons (1.4.6, 1.4.11). The app honours system Increase Contrast and Reduce Motion.
- [ ] Text scales with system text size settings in windows (1.4.4, 1.4.8).
- [ ] No time limits other than reminder intervals the user sets (2.2.3).
- [ ] Error and status messages are announced without moving focus (4.1.3).
- [ ] Target size is at least 44 by 44 points where pointer use applies (2.5.5).
- [ ] The menu bar icon has a full accessible label that changes with state, for example "Vocaster Feedback, Host muted".
- [ ] Help and README use plain language and valid heading order, and meet reading level targets in `docs/accessibility.md`.
- [ ] Manual VoiceOver evidence gate is suspended by Tim. Automated checks and code review still apply.

### Privacy: UK GDPR

Story D1. As a user, I want no personal data collected.

- [ ] No device serial number, Bluetooth address, device name, user name, IP address or audio is read, stored, logged or sent. Fields that hold these are excluded in code, not only ignored.
- [ ] Logs hold event types and timestamps only, stay on the Mac, and are bounded in size.
- [ ] No analytics, crash upload or update ping without a later, explicit Tim decision and a privacy notice.
- [ ] Settings hold preferences only. A chosen output is stored by system identifier, and the privacy notice says so.
- [ ] A privacy notice in the README states what is and is not processed, in plain language.
- [ ] Test fixtures contain no real device identifiers.

Note for Jed: the vendor ID and product ID are model identifiers, not personal data. A user's output device name could reveal personal information if logged, so logs must not hold it.

### Supported-hardware matrix

- [ ] The README holds a matrix with columns: device, firmware, platform, status, evidence.
- [ ] First release row: Focusrite Vocaster Two, USB 1235:8217, firmware identifier 1769, macOS on Apple Silicon, tested on the maintainer's unit.
- [ ] Vocaster One, other firmware, Intel Mac and Windows are listed as "not supported" or "untested", never implied.
- [ ] Adding a row needs hardware evidence recorded in the repository.

### Honest limits

- [ ] Help states plainly that the headphone level dials are not reported by the device, so the app cannot announce them.
- [ ] Help states that Bluetooth power and volume are read, but connection to a phone is not detectable. The app does not say "connected" or "paired".
- [ ] Help states that mixer level and software mute are different controls from the physical dials.
- [ ] Help states that latency depends on the Mac and speech voice, and gives measured figures.
- [ ] Help states the app is independent and not made or endorsed by Focusrite.

### Quality gates

- [ ] Automated tests cover the state model, the event queue, reminder timing, settings and fixtures for simulated device states. The current seven tests are the baseline.
- [ ] Continuous integration builds the app and runs the tests on every pull request.
- [ ] Tests never play audio or open real USB.
- [ ] A smoke test launches the packaged app headless.
- [ ] No release until Carol's checklist and Jed's review pass.

## Part 2: Windows

Windows work starts after the Mac first build. Same user stories M1 to P3 and C1 to D1 apply, with Windows equivalents below.

### Coexistence gate

Story W1. As the maintainer, I want proof that reading device state does not harm the microphone, so that we never ship something that breaks calls.

- [ ] Research records how the Focusrite driver owns the vendor interface on Windows, from primary sources.
- [ ] A transport is chosen that does not replace, detach or disable the Focusrite audio driver, and does not require Zadig.
- [ ] With the reader running, audio capture and playback work and the Focusrite software still works.
- [ ] If coexistence cannot be shown, no Windows build is delivered and the finding is documented. This is an accepted outcome.

### Windows app

- [ ] Tray icon with a full accessible name and a keyboard-reachable menu.
- [ ] Speech through Windows speech (SAPI or equivalent), routed to a user-chosen output, with the same safe-output rules as Mac.
- [ ] The same settings, per-event toggles and launch at login (off by default).
- [ ] Installer needs no Python or developer tools and states its architecture.
- [ ] Uninstall removes the app and its login item and leaves the audio driver untouched.
- [ ] Accessibility: the same WCAG 2.2 AAA criteria apply, tested with Narrator and NVDA using automated checks. JAWS manual testing is not available in the VM evidence set; see below.

### Validation by Windows VM on a Mac

- [ ] Windows is tested in a virtual machine on the Mac with USB passthrough of the Vocaster Two.
- [ ] Every report from this setup is labelled "VM with USB passthrough".
- [ ] This is weaker evidence than real Windows hardware. The virtual USB layer can change timing, driver binding, power and reset behaviour, and the host Mac may keep the device claimed. It cannot prove coexistence with the real Focusrite driver in normal use.
- [ ] Windows status in the hardware matrix stays "experimental, VM-tested" until someone confirms on a physical Windows PC.
- [ ] Tim is asked to approve the VM tool and Windows licence arrangement before it is set up. The cost and licence are not decided here.

## Open questions for Sonja to put to Tim

See the handoff report. They concern the response-time target, Auto Gain wording, product naming, and a physical Windows PC.
