# Step 4 brief: Mac front end on the Rust core, and the unsigned package (for Sean)

Author: Jacob. Date: 2026-12-23. Tier 2. Inputs: `architecture.md` sections 3, 5, 6 and 8, `security-review.md` sections 2, 3, 4, 12 and 13, `design.md` (revision 2), `requirements.md`, `screen-reader-sim.md`, `conformance-pr6.md`, `step3-brief.md`, `answers.md` (Q15, Q16, Q18 to Q23, Q27 to Q31).

## 0. Read this first: confirm names against the code

I wrote this without a shell and without a checkout. I could not read `origin/main`. Every crate, type, function, folder and CI job name below comes from the architecture and the step 3 brief, not from the code. Before you start, run `git ls-tree -r origin/main` and `git show origin/main:<path>` on:

- `crates/accessvocaster-core` (supervisor, `ReaderLauncher`, `Core::on_reader_restarted`, notices, settings schema, announcement types).
- `crates/vocaster-reader` and `crates/vocaster-transport`.
- `crates/accessvocaster-ffi` (it may not exist yet).
- the Swift app folder (expected `apps/macos/`), the Python bridge, its tests and the CI step that runs them.
- `packaging/macos/`, `scripts/check-rust-rules.sh`, `.github/workflows/`.

Write a short "name map" at the top of the first pull request description: each name used here, and what it is called in the code. If a name or a behaviour differs in a way that changes a decision below, stop and tell Sonja for Jacob. If something I ask for already exists, do not redo it.

## 1. Decision: how the Swift app talks to the core

Decision: the C interface (FFI) from `accessvocaster-core`, through `accessvocaster-ffi`. The JSON lines protocol stays between the reader and the core only. The Swift app never reads, parses or sees reader lines.

Reasons:

- Architecture section 3 already says front ends depend on the core through the C interface only. The state model, announcement policy, reminder timer, watchdog and settings validation are in the core and are shared with Windows later. Parsing JSON lines in Swift would copy that logic and let the platforms drift.
- The untrusted-input rules (bounded lines, strict schema, three malformed lines then restart) live in one fuzzed Rust parser. Swift would need a second one.
- The step 3 supervisor and its tests are already built to be driven by a clock and a poll call.

Cost accepted: a small amount of `unsafe` at the boundary, and a build step for the header.

Rules for `accessvocaster-ffi`:

1. A static library (`staticlib`) linked into `Contents/MacOS/AccessVocaster`. No dynamic core library, so there is one less file to sign and patch. The core links no USB or audio code, so libusb stays only in the reader.
2. Does not inherit `workspace.lints` (it needs `unsafe`); keeps `#![deny(unsafe_op_in_unsafe_fn)]`, a safety comment on every `unsafe` block, and the smallest surface. Every other crate keeps `forbid(unsafe_code)`. Add a rule in `scripts/check-rust-rules.sh` that `unsafe` appears only in `accessvocaster-ffi`.
3. Every entry point is wrapped in `catch_unwind`. A panic never crosses the boundary. After a caught panic the core is marked failed, every call returns an error code, and Swift shows the text "AccessVocaster, internal error. Microphone state unknown." and stops all sound.
4. The header is generated (cbindgen, or whatever the code already uses; check) and the generated header is checked in CI for drift. The interface carries a version number function, and Swift refuses to start on a mismatch.
5. Ownership: opaque handle created by `new` and freed by `free`. Strings passed to Swift are borrowed for the duration of the callback only. Swift copies what it keeps. No other memory crosses the boundary.
6. Threads: the core runs on one serial queue owned by Swift. Swift calls `poll(now_ms)` about every 50 ms (conformance-pr6 debt 2) with a monotonic clock. Callbacks are made on that queue; Swift hops to the main thread for UI. The core has no timer thread of its own except the reader pipe reader, which only feeds a bounded channel.
7. Required surface (the full list; anything more goes to Jacob first): `new`, `free`, `abi_version`, `poll`, `set_callbacks`, `get_status` (state enum: no output, output lost, not connected, running with per-microphone mute and gain, paused, busy, untested firmware flag, failed), `on_sleep`, `on_wake`, `on_output_state_changed`, `on_announcement_done`, `settings_get` and `settings_set` (JSON blob in, validation result out), `set_silenced` (the "silence for now" action), `request_status_speech` (the "Speak status" action), `request_test_announcement`. Callbacks: `announcement` (tone id, phrase key, fallback text, priority, supersede group, as in architecture section 3), `status_changed`, `settings_changed`, `notice_seen_persist`. `Core::on_reader_restarted` is called by the supervisor itself and needs no public entry; add it to the API list in `architecture.md` section 3 (conformance-pr6 section 2) if not yet done.
8. Swift owns the label and menu strings (one table, tested as text). The core owns phrase keys and fallback text for speech. Strings that appear in more than one place must match `design.md` section 2, 7 and 9.

Alternative rejected: Swift launches and reads the reader and talks JSON lines itself. Rejected for the reasons above. Alternative also rejected: a Unix socket or XPC service for the core. It adds a second process and a listening endpoint for no gain (security-review section 2: pipe only).

## 2. Sub-steps and order

Each sub-step is one pull request, branched from `origin/main`. 4a must merge first. 4b and 4c can be built in parallel after 4a, but merge 4b before 4c, because 4c's settings window uses the audio pieces.

| Step | Contents | Hardware | Screen reader |
|---|---|---|---|
| 4a | Core bridge: FFI, real launcher, supervision wiring, removal of the Python bridge, persisted untested-firmware notice | Mostly no | No |
| 4b | Audio: engine, tones, phrase cache, output safety, latency test | Latency and listening: yes | No (Tim's ears for "live") |
| 4c | Settings, menu bar, hotkeys, launch at login, welcome window | No for logic | Tim's spot check, optional |
| 4d | Packaging: pinned libusb, bundle, linkage checks, unsigned dmg artifact | Clean-machine test: Tim or VM | No |

Step 4d is separate from the three you asked for only because it changes `.github/workflows/` and needs Jed's Tier 2 review on its own. If the workflow change is small, fold it into 4c.

## 3. Step 4a: replace the Python bridge

### 3.1 Scope

1. `accessvocaster-ffi` as in section 1.
2. The real `ReaderLauncher` in the core (conformance-pr6 debt 1), a security-sensitive item for Jed:
   - The path is derived inside the core from `std::env::current_exe()` (the running app executable), by going to `../Helpers/accessvocaster-reader` within the same bundle. Canonicalise it, and check it is absolute, a regular file (not a symlink), executable, and still inside the bundle directory. No path argument from Swift, settings or the environment in a release build.
   - `Command` with `env_clear()`, no PATH lookup (absolute path only), stdin null, stdout and stderr piped. No shell. No arguments.
   - A separate `test-launcher` cargo feature lets the test harness pass a path. A symbol and string check on the release app proves the feature is off.
   - The reader exits when its stdout pipe breaks. On app quit and on `free`, the core kills the reader and waits for it. A test proves a killed app leaves no reader running (the reader's write fails and it exits).
   - Stderr is read bounded and only accepted if it is one of the fixed fault codes; anything else is dropped and counted as a malformed line.
3. Watchdog restart wired to the real launcher: three seconds with no line, or exit, means kill and relaunch with the existing backoff. One "Reader restarted" announcement.
4. Fix the step 3 findings if not yet fixed on `origin/main` (conformance-pr6 section 6): whole-exchange timeout bounded so a stall plus the heartbeat interval stays under 3 s; one `invalid_reply` fault when a register is disabled; the protocol-facts sentence on bad replies (Jed re-signs). Check first; they were "fix before merge" items.
5. Persist notified firmware identities in the settings blob. The core owns the schema. Swift stores the blob as one JSON file in the app's Application Support folder, file mode 0600, replaced atomically. The `notice_seen_persist` callback fires only after the notice was spoken (step 3 debt 4). Test: restart does not repeat the notice for the same firmware, and does repeat it for a different one.
6. Swift side, minimal: create the core, drive `poll`, show status text in the menu bar item and menu status line, call `on_sleep` and `on_wake` from `NSWorkspace` notifications. The `announcement` callback goes to a sink that writes to the status line only and plays nothing. This is deliberate: audio is 4b, and nothing plays until an output is chosen anyway (design section 8).
7. Delete together, in this pull request: the Python bridge, its tests, any Python requirement in the Swift launch code, any `/opt/homebrew` or `/usr/local` path, and the CI step that runs the Python tests. Port nothing: the seven Python tests were already ported in step 2 (architecture section 7, layer 3). Confirm that the ported tests exist before deleting, and say so in the pull request.
8. Reconcile the Swift menu status text with `design.md` section 9. Note: the "Unsupported Vocaster, reading is switched off" row in design section 9 is out of date after Q27 and Q28. Use the architecture: untested firmware is a one-time spoken notice naming the firmware, then validated controls only. Tell Sonja so Simon updates `design.md`.

### 3.2 Tests (no hardware, no screen reader, no audio)

- FFI: panic caught, version mismatch refused, null handle, double free, callback order, strings copied. Run from a Rust test and a Swift test.
- Launcher: path derivation with a fake bundle layout in a temp folder; refuse symlink, refuse outside the bundle, refuse a missing file; environment is empty (the child prints its environment in a test helper); no PATH use (set a hostile PATH and a hostile `AV_` variable in the test).
- Watchdog and restart through a real child process using the test-build reader with a `sim` scenario (stall, exit, garbage). Reader killed when the app handle is dropped.
- Persistence round trip and the notice rules.
- Swift test: status text for each state is the exact text in design section 2 and 9 (text comparison, no UI).
- The old Python tests are gone and CI is green without them.

### 3.3 Needs Tim

Nothing is required to merge. Tim's hardware run of the step 3 guide (Q31) feeds a fix pass and can happen any time after 4a is on main, because 4a is the first build that runs the real reader inside the app.

## 4. Step 4b: native tone and speech pipeline, output safety

### 4.1 Scope

1. An audio service in Swift behind a protocol (`AudioSink`), with a real implementation on `AVAudioEngine` and a null sink for tests. No other code path plays sound.
2. Output selection by CoreAudio device UID. The engine's output unit is set explicitly to that device before the engine starts, and there is no code path that starts it on the default device. Listen for device add, remove and "is alive" events. On loss: stop the engine, flush the queue, call `on_output_state_changed`, show "output lost" in text. On return: restart on that device only, core says "Announcements resumed". An engine configuration change rebuilds the engine on the same device only (architecture section 6).
3. Forbidden APIs, enforced by a grep rule in `scripts/check-rust-rules.sh` or a new Swift rule script: `AVSpeechSynthesizer.speak`, `NSSpeechSynthesizer`, `NSSound`, `AudioServicesPlaySystemSound`, `NSBeep`, and any use of the `say` command without `-o` to a file. These play to the default output. Document this in the script's output so a future change fails loudly.
4. No output chosen means silent. Choosing the Vocaster's own output goes through the confirmation sheet (design section 8) and shows the warning text (privacy P2). The `Test announcement` plays only on the chosen output.
5. Tones synthesised in code from `design.md` section 6.2: sine tones, 5 ms fades, 48 kHz mono, frequencies 300 to 1000 Hz, mute and unmute cues under 200 ms, repeating reminder up to 300 ms (Q15). Held in memory as buffers. Peak capped at minus 3 dBFS at the top of the volume sliders (Jacob's setting for the "safe volume cap"; architecture section 5).
6. Tone and speech start at the same instant (Q20): two player nodes, both scheduled with the same `AVAudioTime` on the running engine, tone a few dB below speech. If Tim or Carol find that unintelligible, the fallback is tone then speech; keep the choice in one constant.
7. Speech cache, built per user at first run and when voice or rate changes (no Apple speech is shipped; provenance):
   - Rendered with `AVSpeechSynthesizer.write` into sample buffers on a background queue. If a voice cannot write buffers, fall back to `/usr/bin/say -o <file>` by absolute path, with a minimal environment, at cache build time only. Both paths are off the announcement path.
   - Whole phrases, not assembled parts (architecture section 5, which replaces the number-clip idea in design section 7): mute and live for each microphone, selection, Enhance on and off, Auto Gain started and finished, connection phrases, "Reader restarted", output resumed, and gain for each microphone from 0 to 70 dB. About 210. Check the gain range against the capability table before fixing it.
   - Render order: mute and live first, then connection, then the rest. Until a phrase is ready, the tone plays and the phrase is spoken by live synthesis written through the same engine. The menu says "Preparing voices" in text.
   - Location: the user's Caches folder, key = voice identifier, rate, language, app version. Bounded in size (set a limit and evict oldest). Holds no personal data. Never committed, never in the bundle. A test checks the bundle contains no audio files other than none.
   - Open text (voice test, status on demand, error text) uses live synthesis through the engine. Allowed because it is not time-critical.
8. Priority rules from design section 6.2 stay in the core. Swift only reports `announcement_done` and never reorders.
9. Latency harness: a scripted notification through the real core into the null sink, timing the software stages. CI limit 20 ms at the 99th percentile (architecture section 7, layer 6). Add a Swift-side measure of "announcement callback to buffer scheduled", limit 5 ms at the 99th percentile on the CI runner, with a note that runner timings are noisy and the gate may be loosened only with Jacob's agreement.
10. The Q10 scope in help text: the 100 ms target applies to the tone and to cached phrases on wired and built-in outputs; Bluetooth outputs are marked "Bluetooth: delay cannot be removed" in the Output menu text; gain is measured from the end of the 180 ms settle; live synthesis is slower.

### 4.2 Tests

No hardware, no audio, no screen reader:

- Null sink asserts: engine never started without a device UID; loss flushes the queue; return resumes on the same device; configuration change keeps the device; no output chosen means no sink call; the forbidden API grep passes.
- Tone buffer tests: length, peak under the cap, fade ends at zero, frequencies in band, mute and unmute cues differ in pitch pattern not level.
- Cache tests with a fake synthesiser: key change rebuilds, size bound, render order, fallback to live synthesis, fallback to the `say` route chosen when write fails, no file outside the Caches folder.
- Latency harness as above.

### 4.3 Needs Tim

- Measured hardware latency on a wired output and a built-in output: button press to sound, and the software-to-output stage. Record in `docs/evidence/` with no identifiers.
- Listen test for "Host live." and "Guest live." in Tim's voice at his usual and fast rates (design section 7, Q16). If misheard, the fallback is "unmuted" after a 150 ms pause, built into the cached clip.
- Whether tone and speech together are intelligible.
- Confirm no speech reaches the default output when the chosen output is unplugged.

## 5. Step 4c: settings, menu bar, hotkeys, launch at login

### 5.1 Scope

1. Menu bar item, labels and menu as `design.md` section 2 with the screen-reader-sim fixes: finding 1 short labels, state first; finding 4 "Reminder while muted" in the menu and "Reminder events" in the Announcements submenu; item order exactly as in design. Icon is a monochrome template image with the four shapes; the label is set on the status item's button and updates in place; changes are spoken by the pipeline, not by the label update.
2. Settings window, one scrolling form, groups as design section 5 (Output, Voice and volume, What to announce, Muted reminder, Keyboard shortcuts, Startup, About), heading level 2 for each. Findings 2, 5, 6, 7 and 8 apply:
   - Output: focus order pop-up, warning text, test button; the warning is also the pop-up's accessibility description.
   - Host gain and Guest gain inside a group named "Gain announcements".
   - "Launch at login": the check box value is the only statement of state (no extra static text).
   - Shortcut recorder: its own accessibility role and a value in words, "none" when unset.
   - "Host Enhance is on" wording is in the phrase table (4b).
3. Settings stored through the core schema: voice, rate (step 5), speech and tone volume (capped), per-event toggles, Host and Guest gain toggles, reminder on or off, interval 5 to 120 seconds default 30, per-microphone reminder, hotkeys, notified firmware identities (4a), chosen output UID. The core validates ranges. Each change applies and persists at once, no Save button. A corrupt or unknown-version blob falls back to defaults and shows one line of text; it never crashes.
4. Launch at login: `SMAppService.mainApp` (macOS 13). Off by default. Show the real system status, including the "requires approval" state, in the check box value in words, and give the System Settings route in text. Never write a login item by another route. The bundle identifier must be stable for this to work; use the one constant from 4d.
5. Hotkeys: unset by default (Q23). Register with `RegisterEventHotKey`, which needs no Accessibility or Input Monitoring permission; verify on Tim's Mac. Do not use an event tap or a global `NSEvent` monitor, which do need permission. Three actions only: Speak status, Reminder on or off, Silence for now. None touches the device. On registration failure show "Hotkey unavailable: used by another app" in the field and the window status line. Reject combinations that use the screen reader modifier keys (Control plus Option together) and plain single characters (2.1.4). Conflict detection among the three.
6. Welcome window once at first launch (design section 8), "Choose output" opens Settings at the Output group. After choosing an output: test announcement then "Ready."
7. Help and About text with the independence statement, the "reads state and never changes a setting" wording, the Bluetooth and dial honest limits (requirements), and the untested-firmware explanation.
8. Accessibility: native controls only; use accessibility labels, roles and values explicitly where the control is custom (the recorder). Run `performAccessibilityAudit` or an equivalent accessibility-tree test if the CI runner can host a window; if it cannot, record that and rely on text-based tree tests of label, role and value. Carol's automated checks apply.

### 5.2 Tests

No hardware and no screen reader:

- Settings round trip, defaults, corrupt blob, range clamps, reminder interval bounds, hotkey unset by default, volume cap.
- Menu and label text tests for each state (design section 2 and 9).
- Focus order and accessibility description assertions on the view model or accessibility tree.
- Launch at login behind a protocol (`LoginItem`) with a fake; one real-API test only if the runner allows it, else manual.
- Hotkey registration behind a protocol with a fake; rejection rules tested.

### 5.3 Needs Tim

- A VoiceOver pass over the menu and Settings window. The manual evidence gate is suspended, so this is a recommended spot check, not a gate. Report anything read twice, out of order or without a value.
- A real login: set launch at login, log out and in.
- A real hotkey set, with VoiceOver on.

## 6. Step 4d: unsigned package built by CI (Q29 C)

Tier 2: Jed reviews every workflow change. Signing and notarisation are not part of this step; the release workflow with a protected environment is not part of this step either.

### 6.1 Pinned libusb

- `packaging/macos/libusb.lock` records: version, source URL, SHA-256. Do not guess any value. Download the release tarball from the project's own release page, compute the SHA-256 with `shasum -a 256`, and give Jed the source so he can check it against a second source (the project's published checksum or signature) before merge.
- `packaging/macos/build-libusb.sh` downloads, verifies the checksum and fails on mismatch, builds with the install name `@rpath/libusb-1.0.0.dylib` (check the real file name after the build), once for arm64 and once for x86_64, then joins them with `lipo` if a universal build is made. Extract into a fresh empty directory; never run anything from inside it.
- The reader is built against that output only, by setting `PKG_CONFIG_PATH` (or the equivalent) to the pinned build, never to Homebrew. Linker arguments add the rpath `@loader_path/../Frameworks`. Hosted runners have Homebrew libusb installed, so a check proves the reader did not pick it up.
- NOTICE gets the exact libusb version, the LGPL text and notice, a link to the exact source and to the build script, and the replacement route (security-review section 3, section 13 item 6).

### 6.2 Bundle and checks

Layout as architecture section 8: app executable, `Contents/Helpers/accessvocaster-reader`, `Contents/Frameworks/libusb-1.0.dylib`, `Info.plist`. Tones are generated in code and no audio is shipped.

Build script `packaging/macos/build-bundle.sh` and a check script `packaging/macos/check-bundle.sh`, both run in CI, both fail the build on any finding:

1. `otool -L` on every binary: only system libraries, `@rpath`, `@loader_path`.
2. No `/opt/homebrew` or `/usr/local` string in any binary or plist.
3. The release reader and app contain no `sim` code and no `test-launcher` code (symbol and string check).
4. No networking frameworks linked (no `Network`, `CFNetwork` and similar in `otool -L`; list them in the script).
5. Deployment target is macOS 13.0, stated in `Info.plist` and in the README.
6. No stray files: no `.p12`, no settings file, no `.env`, no `inputs/` or `diagnostics/`, no audio files.
7. Bundle identifier comes from one constant. It is neutral and tied to the project name, not Tim's domain (architecture section 8). Tim sets the value; use a clearly marked placeholder until then, and note the value must not change after users enable launch at login.
8. Ad-hoc sign each nested item inside-out (libusb, helper, then app) with `codesign -s -`, never `--deep`. Needed for the arm64 build to run at all. Hardened runtime stays off until Q29 is decided; record that.
9. Smoke test of the release bundle with no device: launch, status reads "not connected", quit, no reader left running (architecture section 7, layer 8). The test-bundle smoke test with a `sim` scenario and the null sink also runs.

### 6.3 Architecture slices and the artifact

- Build arm64 on the hosted runner. Cross-build x86_64 with the Rust target and the libusb configure `--host`. Make a universal bundle only if both slices build and the x86_64 slice can be run (Rosetta on the runner, if available, or Tim's Intel Mac). If the x86_64 slice cannot be run, produce an arm64 dmg only, named so, and an x86_64 dmg only once tested. Never ship an untested slice unlabelled. File name carries the version and the architecture, for example `AccessVocaster-0.1.0-arm64.dmg`.
- `packaging/macos/make-dmg.sh` builds the `.dmg` with the app and a text file pointing to the README first-open steps (no installer scripts, drag to Applications). It writes a `.sha256` file beside it.
- The CI job uploads the dmg and checksum as a workflow artifact only, with a short retention period. It creates no release, no tag and no draft release. The job has read-only token permissions, actions pinned to full commit hashes, `--locked` builds, and no secrets.
- The README first-open instructions for an ad-hoc signed app: the right-click Open route with the risk stated, keyboard steps through System Settings, Privacy and Security, how to check with `shasum -a 256`, and how to uninstall (remove the app, the login item, the settings file and the cache folder). Do not tell users to disable Gatekeeper or run `xattr -d` as the normal route (security-review section 13, item 9).
- SECURITY.md with a private reporting route, if not already present (section 13 item 10).

### 6.4 Tests and what needs Tim

No hardware: all of the checks in 6.2 run on the hosted runner, and `shasum` of the artifact is recorded in the job summary.

Needs Tim or a spare Mac or macOS virtual machine: the clean-machine test (open the dmg, drag, first open, run with no developer tools, device plugged in). Record in `docs/evidence/`. Until then the README marks the package "not yet tested on a clean machine".

## 7. Hardware and evidence list for Tim (all after the relevant sub-step)

1. Step 3 guide run (Q31), on any 4a build.
2. 4b: latency measurements, "live" listen test, tone with speech, unplugged output.
3. 4c: VoiceOver spot check, login test, hotkey test.
4. 4d: clean-machine install; audio coexistence with the reader running and polling every 25 ms (conformance-pr6 section 4), including 100 open and close cycles.
5. Later, not in step 4: 24 hour soak, Windows work.

## 8. Do not

- Parse reader lines in Swift, or add a socket, XPC service or listening endpoint.
- Take the reader path from settings, the environment or the caller in a release build.
- Start the audio engine on the default device, or call any API that plays to the default output.
- Ship speech audio, tones as files, Python, Homebrew paths or a libusb you did not build from the pinned tarball.
- Add network code, an update check, analytics or crash upload.
- Add a write path to the device, or any hotkey that changes the device.
- Sign with a Developer ID, notarise, or create releases (Q29 C).
- Change `.github/workflows/` without Jed's review, or widen the C interface beyond section 1 without telling Jacob.
- Put device identifiers, output device names or personal data in logs, fixtures, evidence or pull request text.

## 9. Acceptance for step 4 as a whole

1. The app runs on the Rust core and the Rust reader only; no Python, no Homebrew path anywhere in the repository or the bundle.
2. All tests in sections 3.2, 4.2, 5.2 and 6.4 pass in CI; `cargo fmt`, clippy with warnings denied, `cargo deny`, `scripts/check-rust-rules.sh` pass.
3. The null-sink tests prove no default-output path.
4. CI uploads the unsigned, ad-hoc signed `.dmg` and its checksum as an artifact on every pull request that touches packaging, and nothing is published.
5. Jed has reviewed the launcher (4a) and every workflow change (4d); Carol's automated checks pass.
6. Tim's hardware items are listed in `docs/evidence/` as done, or recorded as open with the reason.

## 10. Open items for Sonja

- Bundle identifier value (Tim decides; placeholder until then).
- `design.md` section 9 row "Unsupported Vocaster" and section 7 "assembled gain clips" are out of date; Simon to update after Q27, Q28 and the architecture.
- Architecture section 3 API list: add `Core::on_reader_restarted` (conformance-pr6).
- Whether Tim wants an Intel Mac test before any x86_64 slice is shipped.

<!-- TASK -->
- [ ] Update design.md sections 7 and 9 for Q27, Q28 and whole-phrase gain clips `priority:low` `owner:simon` `from:jacob-step4`
<!-- /TASK -->
