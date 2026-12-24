# Architecture: AccessVocaster

Status: draft for Jed (security governance), Sean (build) and Sonja. Tier 2. Date: 2026-12-23. Author: Jacob. Decision record: `adr-001-portable-core.md` in this folder.

## 1. Summary

AccessVocaster is a read-only companion for the Focusrite Vocaster Two. It reads hardware state over the device's vendor control interface and announces changes by tone and speech on a user-chosen output.

The architecture has three layers.

1. A reader helper program (Rust) that is the only code that touches USB. It runs as a separate process so a crash or hang can be killed and restarted, and the operating system then frees the USB claim.
2. A portable core library (Rust) that holds the state model, the announcement policy, the reminder timer and the settings schema. It has no audio and no USB code. It is identical on Mac and Windows.
3. A thin native front end per platform: Swift and AppKit on Mac, and a Windows front end chosen when the Windows work starts. The front end owns menus, windows, audio playback, speech rendering, output selection and login launch.

The Python layer and the Homebrew dependencies of the prototype go away. The tested ideas of the prototype stay: one serialised read-only transport, structural reply checks (no firmware lock, see section 4), command allow-list, a pure state model, 180 ms gain settle, and no fallback to the default output.

## 2. Stack choice and why

Q6 gave the decision to Jacob. The choice is a Rust core with native front ends. Reasons:

- Relocatable packaging (K1) is hard with Python. An embedded interpreter is large, slow to start, and a second thing to sign and patch. Removing Python removes the problem.
- One implementation of the protocol, state model and announcement policy serves both platforms. Keeping Swift for Mac and writing a second copy in C# for Windows would let the two drift, and every fix would be made twice.
- The device parser handles bytes from outside the process. Rust gives memory safety there, plus strong fuzzing and property-test tooling. C does not.
- A clean Rust implementation of the protocol, written from the hand-written capability table and live observation, also gives a clean provenance story under Apache-2.0 (see `derivation-check.md`).
- Native front ends keep VoiceOver, JAWS and Narrator behaviour correct. Cross-platform toolkits (Qt, Electron, wxPython, Tauri) were rejected because their menu bar, tray and focus accessibility is not reliably native.

Costs, accepted: three languages over the project's life (Rust, Swift, and a Windows UI language), a C interface between core and front ends, and a Rust toolchain in CI. See the ADR for alternatives.

## 3. Module boundaries

Rust workspace crates, from the bottom up:

- `vocaster-protocol`. Pure functions, no I/O. Frame encode and decode, response validation, the capability table (offsets, types, ranges, evidence status), and the snapshot parser. A `RegisterId` enum is the only way to ask for a read, so arbitrary offsets cannot be built. The command allow-list lives here. The snapshot type has no field for serial number, Bluetooth address or device name, so those cannot be read, stored or logged (D1 enforced by type, not by convention).
- `vocaster-transport`. A `Transport` trait with three operations: open, control transfer and wait for notification, plus close. Implementations: the Mac libusb transport, the simulated transport (fixtures, behind a `sim` feature), and the Windows transport (not chosen; see section 5).
- `vocaster-reader`. The helper executable. It runs the connection state machine over a `Transport`, produces timestamped snapshots, and writes them to standard output as versioned JSON lines. It reports faults as typed codes: not found, busy, untested firmware (notice, not a stop), invalid reply, transfer error, timeout.
- `accessvocaster-core`. The state model (known, unknown, disconnected), event detection, the announcement policy (priority, coalescing, stale-drop, 180 ms gain settle, mute never dropped), the reminder scheduler, and the settings schema with validation. All time comes from an injected clock, so tests are deterministic. This crate also supervises the reader: spawn, heartbeat watchdog, kill, restart with backoff.
- `accessvocaster-ffi`. The C interface. A static or dynamic library plus a generated header. The core calls the front end back with an `Announcement` (tone id, phrase key, fallback text, priority, supersede group) and the front end reports `announcement_done` and `output_state_changed`. The front end never decides priority. The header is hand written and a test checks it against the Rust source (conformance-pr7, decision 2), not generated.
  - Core API list (checked against `api.rs` at PR 11): `Core::new(clock, settings)`, `tick`, `on_reader_message` (earlier drafts said `on_reader_event`), `on_output_state`, `on_sleep`, `on_wake`, `next_announcement`, `announcement_done`, `settings_json`, `apply_settings_json`, `status_view`, `status_text`, `set_silenced`, `request_status_speech`, `request_test_announcement`, and `Core::on_reader_restarted` (called by the supervisor, not exposed over the C interface).
  - Settings schema (version 1, `settings.rs`) now holds, besides the step 2 fields: voice, rate (50 to 200 percent, steps of 5), speech and tone volume (0 to 100), chosen output UID, welcome seen, per-event switches (mute, gain with Host and Guest, selection, connection, reminder events, Enhance, phantom power, Auto Gain, Bluetooth), three hotkeys, and notified firmware. A hotkey is one whole number (modifier bits above a 16 bit key code, zero means unset). The core enforces: at least one of Command, Control or Option, never Control with Option together, and no two actions on one key. Key codes are the platform's own, so a settings file is not portable between platforms.
  - C interface: `av_abi_version`, `av_new`, `av_free`, `av_set_callbacks`, `av_poll`, `av_get_status`, `av_on_sleep`, `av_on_wake`, `av_on_output_state_changed` (values: available, lost, none chosen, chosen), `av_on_announcement_done`, `av_settings_get`, `av_settings_set`, `av_set_silenced`, `av_request_status_speech`, `av_request_test_announcement`. Callbacks: `announcement`, `status_changed`, `settings_changed`, `notice_seen_persist`. ABI version 1.

Front end responsibilities (per platform):

- Menu bar or tray item, accessible label, menus and the settings window.
- Audio service: output selection by stable system identifier, tone and phrase playback, speech rendering and the phrase cache.
- Output monitoring, sleep and wake notifications, login item, global hotkeys.
- Persisting the settings JSON that the core defines. The core owns the schema, ranges and defaults; the platform only stores the blob (Mac: one file in Application Support, mode 0600, atomic replace). The platform keeps no setting of its own; a legacy preference is read once, copied into the core, then deleted.
- Global hotkeys: Mac uses Carbon `RegisterEventHotKey` (no permission prompt), behind a registrar protocol. A hotkey only calls an app action and never reaches the device. No event tap or global event monitor, enforced by `scripts/check-swift-audio-rules.sh`.
- Login item: `SMAppService.mainApp`, off by default, behind a protocol.

Dependency rule: front ends depend on the core through the C interface only. The core depends on no audio or UI library. The reader depends on nothing but the protocol and transport crates.

## 4. Read-only USB transport on macOS

Facts from the prototype, verified on the maintainer's unit (see `HANDOVER.md`): VID 1235, PID 8217, firmware identifier 1769, interface 3 is a vendor class interface with an interrupt IN endpoint at 0x83, and the audio interfaces are 0 to 2. Claiming interface 3 did not touch interfaces 0 to 2, and Vocaster Hub was not needed.

Rules the transport enforces in code, each with a test:

1. Open only a device whose vendor and product identifiers are on the capability table. The app is not tied to one firmware version (Q27, Q28). The capability table holds a "tested with" firmware list, shown in help and the hardware matrix. Firmware not on the list is "untested", not refused. On first connection to untested firmware the app announces once, naming the firmware, that it is untested, and records that it has done so for that firmware. It then announces only controls whose replies pass validation (validated controls).
   Structural checks stay on every reply for every firmware: frame length, sequence match, error-code field, value within the table's range and type, and register id on the allow-list. A reply that fails a check is dropped, never announced, and that control is reported "unknown". Repeated failures on a control stop reads of that control. The command allow-list and read-only rules below apply to all firmware. Replaces the firmware lock of R-0.3.
2. Claim interface 3 only. Never claim, detach, reset or alter interfaces 0 to 2. Never call device reset, set configuration, set alternate setting or detach kernel driver.
3. The command allow-list holds three commands: the two session-start commands and the read-data command. The prototype's guard already does this. Session-start commands are classified by Jed as "initialise session, no setting change" in the protocol facts document, and Jed signs that classification.
4. Reads go through `RegisterId`, which limits them to the registers in the capability table.
5. A busy claim returns the typed fault "busy". The reader never forces the claim. Backoff: 1 s, 2 s, 5 s, then every 5 s.
6. Every transfer has a timeout of at most one second, so a stalled device cannot block the reader for long.

Coexistence with the Focusrite audio driver on macOS: the audio class interfaces belong to the system audio driver and the reader does not touch them. Interface 3 is the only claim. The prototype evidence covers one Mac and one firmware. The release gate adds a recorded test: play and record audio through the Vocaster while the reader runs, and across 100 open and close cycles, with no dropout. Evidence goes into `docs/evidence/`.

Library: the first Mac transport uses libusb through the `rusb` crate, with libusb as a dynamic library inside the app bundle (see section 8). The helper is its own executable, so libusb is never linked into the app process. A native IOKit transport is possible later and would drop libusb; it is not needed for the first release.

### Windows (not yet decided)

The Focusrite driver on Windows owns the device in a way not yet researched from primary sources. WinUSB, and so libusb, normally needs the device or interface bound to the WinUSB driver. That could displace the Focusrite driver, which is out of scope (brief, requirements W1). No transport is chosen here, and none is assumed to exist.

The gate work, in order, is a research spike for Sean and Jed:

1. Establish from Focusrite documentation and from observation how the driver binds the device: whole composite device, or per interface.
2. List the candidate transports that leave the audio driver untouched. For each, record the evidence and the risk. A per-interface WinUSB binding for interface 3 alone would still need an installed driver package and Tim's approval; it is a candidate only, never a default. Third-party leads named in the handover are different Scarlett models, are unproven here and have their own licences.
3. Prove coexistence on the VM first and, if possible, a physical PC, before any build is delivered.

The `Transport` trait is the seam: if a Windows transport is found, it is one new crate. If none is found, the project ships Mac only and documents the finding (accepted outcome, W1).

## 5. Speech and tone pipeline

### Flow

1. The reader sees a change and stamps the snapshot with a monotonic time (t0, when the read that revealed it completed).
2. The core detects the event, applies the policy and calls the front end with an `Announcement`.
3. The audio service schedules a pre-rendered tone and, if speech is on, a pre-rendered phrase on a running audio engine bound to the chosen output.

Two things make this fast. The audio engine is started when an output is chosen and kept running, so there is no start-up cost per event. Tones and the closed set of phrases are held in memory as sample buffers, so there is no synthesis and no process spawn per event.

### Notification-driven reading

The prototype sleeps 60 ms between reads, which adds up to 60 ms of delay on its own. The reader waits on the interrupt endpoint instead. When the device sends a notification, the reader reads only the register groups that changed. The prototype already reads the notification during commands, and the facts document records which notification bits map to which register groups, confirmed on hardware. Where a group is not confirmed, a poll every 25 ms is the fallback for that group. Either way detection takes at most about 25 ms.

### Speech assets

- Mac: phrases are rendered on the user's own Mac with the system speech synthesiser into sample buffers (the `write` function of `AVSpeechSynthesizer`, with the prototype's `say` command as the fallback if a voice cannot write buffers). Never from a shipped file. This matches `provenance.md`: nothing from Apple voices is distributed.
- The closed set is whole phrases, not assembled parts: mute and live for each microphone, selection, Enhance, Auto Gain, connection, output, and gain for each microphone for 0 to 70 dB. That is about 210 phrases, roughly 10 MB in memory. Whole phrases sound natural. Simon's note about assembling gain from number clips is not needed.
- Render order: mute and live phrases first, then connection, then the rest. During the first run, before a phrase is ready, the tone plays and the phrase uses live synthesis. The menu says "Preparing voices" in text.
- The cache lives in the user's caches folder, keyed by voice, rate, language and app version, and is rebuilt when the voice or rate changes. It holds no personal data and is bounded in size. It is never committed or shipped.
- Open text (voice test, status on demand, error text) uses live synthesis through the same `write` path into the engine. This keeps the safe-output rule: system calls that speak directly go to the default output, so they are not used.

### Is under 100 ms feasible?

Q10 sets a target of under 100 ms. Defined measure: from t0 (register read complete) to the first sample of the cue or phrase being handed to the output device, plus the output device's reported latency. The device's own button-to-host delay is outside the measure and is measured separately once.

Estimated budget for mute and unmute, before measurement:

- Notification to host and register read: 5 to 20 ms.
- Pipe to core, policy, call to the front end: under 2 ms.
- Schedule on the running engine: under 2 ms.
- Output buffer: about 10 to 30 ms on a built-in or wired USB output with a 128 to 256 frame buffer.

Total: roughly 20 to 55 ms. These are estimates. Sean's latency tests measure the first three stages in CI and the output stage on hardware.

Verdicts:

- Cue tone: feasible. Expected comfortably inside 100 ms on wired and built-in outputs.
- Speech from the cached closed set: feasible by the same path, because playing a cached phrase costs the same as playing a tone. It depends on the cache being ready.
- Speech by live synthesis: not feasible. The prototype measured about 1.07 s for a spoken phrase through `say`, and in-process synthesis still has start-up cost that varies by voice. Live synthesis is allowed only for text that is not time-critical.
- Bluetooth outputs: not feasible. Bluetooth audio adds delay that the app cannot remove, often well over 100 ms. Help says so, and the Output menu marks Bluetooth outputs in text.
- Gain: the 180 ms settle is deliberate (G1). The target is measured from the end of the settle window for gain.
- The Vocaster's own output is a valid choice for measurement but carries the privacy warning (P2).

Where the tone and speech overlap. Simon's design has the tone first and speech after it. A 120 ms tone followed by speech puts the speech start past 100 ms. To keep speech inside 100 ms for mute and unmute, both start at the same instant on two players, with the tone slightly lower in level. This is a design choice, not a technical limit; Simon and Carol should confirm it is intelligible. If not, the fallback is that the tone alone meets 100 ms and speech follows it.

Safe volume cap: tone and speech peaks are capped at about minus 3 dBFS at the highest slider setting. Simon marked this "Jacob to set".

### Windows pipeline

The same flow. Phrases render once per user into buffers using the Windows speech API (SAPI or the newer WinRT synthesiser, decided with the Windows front end), and play through a shared-mode audio session on the chosen endpoint using a low-latency client. Same cache rules, same live-synthesis rule.

## 6. Reconnect, output loss and recovery

### Reader state machine

States: searching, opening, initialising, running, busy, fault. Untested firmware is a flag on running, not a state. Hot-plug events trigger a search; a one-second enumeration poll is the fallback. Any transfer error drops to searching and releases the claim.

### Supervision

The core runs a watchdog. The reader sends a heartbeat at least every second even when nothing changes. If three seconds pass without one, or the process exits, the core kills it (so the operating system frees the USB claim), starts a new one, and announces "Reader restarted" once. Because the reader is a separate process, there is no way for a stuck USB call to hang the app or leave a handle open.

Announce rules (design sections 6 and 9): each condition once, not repeated until it changes. Disconnect and unknown state: mute reminder stops at once, and the menu says "Microphone state unknown".

### Sleep and wake

On sleep the core stops the reminder and the reader is stopped. On wake the reader restarts and the normal reconnect rules apply. The app speaks only if a state changed while asleep.

### Output loss

- The chosen output is stored as the system's stable identifier, not its name. On Mac this is the CoreAudio device UID.
- The audio service watches device add, remove and "is alive" events. On loss it stops the engine, flushes the queue, tells the core, and the core stops the reminder. The menu and icon label show "output lost" in text.
- The engine's output is always set explicitly to the chosen device. There is no code path that starts it on the default device. Tests assert this.
- When the device returns, the engine restarts on it and the app plays "Announcements resumed".
- A configuration-change event from the system (for example, a sample rate change) rebuilds the engine on the same chosen device only.

### Hub conflict

If interface 3 is claimed by Vocaster Hub or another program, the reader returns "busy". The icon label and menu say so in plain words, the phrase is spoken once, then every five minutes at most, and the reader retries quietly with backoff. It never forces the claim.

## 7. Test strategy

Principle: no test plays audio or opens real USB (quality gates). The simulated device stands in for the hardware.

Layers:

1. Protocol unit tests with golden byte fixtures. Frames are built by hand from the facts document, with no real identifiers. Cases include short transfer, wrong sequence, error code set, unknown firmware, out-of-range value, and the rule that a sent sequence of 1 may return 0.
2. Property tests and fuzzing on the response parser. Property tests run on every pull request. Fuzz runs are scheduled nightly.
3. State model and policy tests with a virtual clock. The seven Python tests are ported one for one as the baseline, then the old tests are deleted. New cases: ten mute toggles in ten seconds, mute during gain playback, gain settle, reminder per microphone, disconnect clears reminder, unknown is never unmuted.
4. Simulated device scenarios. `SimTransport` plays timeline files: connect snapshot, events at set times, unplug and replug, busy claim, stalled transfer, garbage response. Files are plain data under `fixtures/scenarios/`. A scenario for ten rapid unplug and replug cycles checks for no duplicate reader, no leaked handle and a correct final state.
5. Front end tests. Swift tests drive the audio service against a null sink behind a protocol, so no sound is made. They cover output loss, resume, no default fallback, and settings round trip. Menu labels are tested as text.
6. Latency test in CI: the path from scripted notification to the null sink call is timed, with a pass limit of 20 ms at the 99th percentile for the software stages. Hardware latency is a recorded manual test.
7. Soak. Hosted CI jobs stop at six hours, so the 24 hour soak (C1) is two parts. A nightly accelerated simulated soak (many events per second, reader killed at intervals) runs in CI. The real 24 hour run happens on the maintainer's Mac with the device, with evidence recorded. Limits, set here: after a one-hour warm-up, resident memory growth at most 2 MB over 24 hours; open file handle count and thread count constant to within one; zero leaked USB claims.
8. Smoke test. The test bundle (built with the `sim` feature) is launched headless with a scenario and a null audio sink, and its status is checked. The release bundle, which has no `sim` feature, is launched with no device and must report "not connected". A bundle check confirms the release build contains no simulation code.
9. Hardware checks (manual, recorded): a script writes an evidence file with no identifiers. It covers mute and unmute, both gains, selection, Enhance, reconnect, and the audio-coexistence test in section 4.

Fixtures hold no real serial numbers, Bluetooth addresses or device names. Jed's scan covers `fixtures/`.

## 8. Relocatable packaging

Mac app bundle layout:

- `Contents/MacOS/AccessVocaster` (Swift front end, links the core library).
- `Contents/Helpers/accessvocaster-reader` (Rust helper).
- `Contents/Frameworks/libusb-1.0.0.dylib` (LGPL, built from pinned source, install name rewritten to a path relative to the bundle).
- Resources: tones are generated in code. No speech files are shipped.

Rules:

- No Homebrew, no external Python, no external libusb. Build script check: `otool -L` on every binary lists only system libraries and `@rpath` or `@loader_path` entries, and a search for `/opt/homebrew` and `/usr/local` in every binary and plist finds nothing. This check runs in CI and fails the build.
- Architecture: a universal binary (arm64 and x86_64) if both slices can be built and the x86_64 slice tested on an Intel Mac. Otherwise ship arm64 only, labelled so in the file name and help, and a separate x86_64 package only once tested. Never ship an untested slice unlabelled.
- Minimum macOS version: proposed macOS 13, because the system login item API needs it. To be confirmed against the test Mac.
- Package format: a disk image (.dmg) holding the app, or a signed installer (.pkg). Recommended: .dmg, because it needs no installer privileges and the app is dragged to Applications. Built by a script, with a SHA-256 checksum file.
- Pinned, checksummed libusb: `packaging/macos/` holds the libusb version, source URL and SHA-256. The build script downloads, verifies the checksum and fails on mismatch, then builds the dylib with an `@rpath` install name.
- Speech: no Apple-generated audio is shipped. The speech cache is built per user on first run (section 5).
- Bundle identifier: neutral, tied to the project name, not Tim's domain (Jed's finding). Tim decides the exact value.
- libusb obligations: LGPL text, notice and a source offer in `NOTICE`; the dynamic library can be replaced by the user. The helper's own code is Apache-2.0.
- Clean-machine test: a clean macOS virtual machine with no developer tools (UTM supports this on Apple Silicon), or a spare Mac, before every release. Hosted CI runners have Homebrew installed, so the linkage check, not the runner, is the proof in CI.

### Signing, notarisation and the install experience

Plainly: installing from the internet without Gatekeeper warnings needs Developer ID signing and Apple notarisation. That needs a paid Apple Developer Program membership, held by Tim or an organisation he names, a Developer ID Application certificate (plus a Developer ID Installer certificate for .pkg), and an App Store Connect API key or app-specific password for notarisation. Hardened runtime must be on, and the app, helper and dylib must each be signed inside-out. This revisits Q21. Without it, macOS blocks the first open, and a screen reader user must go through System Settings, Privacy and Security, which is hard to do and trains users to lower their guard.

Options:

- A. Developer ID signed, notarised and stapled .dmg. Recommended. Opens with no warning, works offline.
- B. Ad-hoc signed, unnotarised .dmg with keyboard-only instructions. No cost, poor experience, acceptable only as a pre-release or beta.
- C. Users build from source. Rejected by Tim's requirement.

Secrets handling: signing and notarisation credentials live only as secrets in the protected GitHub environment, never in the repository, logs or release notes. Jed reviews the workflow (Tier 2).

Order of work:

1. Tim decides A or B for the first release, and whether to enrol in the Apple Developer Program.
2. Sean builds the unsigned bundle and the linkage check, then the pinned libusb build and the .dmg script, with ad-hoc signing.
3. Clean-machine test in a macOS VM (section 8 rules), and on an Intel Mac if a universal build is claimed.
4. If A: add Developer ID signing and notarisation to the script, tested locally, then to the release workflow.
5. Release workflow: manual trigger, protected environment with Tim as required reviewer, builds, checks, checksums, creates a draft release. Carol and Jed sign off, Tim publishes by hand.

### What still depends on the Python bridge being replaced

The package cannot be built from the prototype. It is blocked until: the Rust protocol crate and reader replace the C and libusb helper and the Python bridge; the core replaces the Python state model; the Swift front end drops its Python process launch and Homebrew paths; and the speech cache replaces any shipped or `say`-only audio. Until then the prototype remains developer-only.

## 9. Continuous integration

GitHub Actions, with minimal token permissions (read-only by default), actions pinned to full commit hashes, and the template's existing workflows kept where they apply. CI changes are Tier 2 for Jed's review.

On every pull request:

- Rust: format check, clippy with warnings as errors, unit and property tests on a Mac runner and a Windows runner (core and protocol only on Windows; no front end yet).
- `cargo deny` for licences (allow Apache-2.0, MIT, BSD, ISC, Unicode; deny GPL and AGPL) and for known advisories. Dependency lockfile committed.
- Mac: build the front end, run Swift tests, build the test bundle, run the smoke test and the linkage check, build the release bundle and run its no-device smoke test.
- Secret and personal-data scan, plus a check that nothing from `inputs/`, `diagnostics/` or the vendor register map is tracked.
- Documentation checks: heading order and reading level, using the template's existing tools.

Nightly: fuzz run and accelerated soak.

Release: a manual workflow, run behind a protected GitHub environment that needs Tim's approval, builds the package, produces checksums and creates a draft release only. Tim publishes it by hand, after Carol's and Jed's sign-off. See section 8.

## 10. Windows validation in a UTM Windows 11 virtual machine

Tim chose UTM with Windows 11 (Q11). Limits to state in every report, labelled "VM with USB passthrough":

- On an Apple Silicon Mac, UTM runs Windows 11 for ARM natively, or Windows 11 for x64 by slow emulation. Whether Focusrite publishes a driver that runs on Windows for ARM is not yet verified. A kernel driver built for x64 will not load in an ARM guest. Step zero is to check this from Focusrite's own downloads. If there is no ARM driver, the choices are x64 emulation (slow, but the real x64 driver loads) or a physical Windows PC. Tim should be told which applies before the VM is built.
- Passthrough hands the whole USB device to the guest. The Mac loses the Vocaster while the guest has it, and the Mac app must be quit first.
- The virtual USB layer can change timing, power and reset behaviour. A pass proves nothing final about coexistence with the real driver on real hardware.
- Windows licence and any Focusrite software download are Tim's to supply and approve.

Planned VM tests, in order: device visible in guest; Focusrite driver installed and audio works; reader runs and audio capture and playback continue; 100 open and close cycles; unplug and replug by the VM's USB menu; sleep and resume. Narrator and NVDA are used with automated checks, and JAWS is out of the VM evidence set. Status in the hardware matrix stays "experimental, VM-tested" until a physical PC confirms.

## 11. Repository layout

The template's `.claude/`, `.github/`, `docs/`, `scripts/` and `ci-tools/` stay as they are. Added:

- `Cargo.toml`, `Cargo.lock`, `deny.toml`, `rust-toolchain.toml` at the root.
- `crates/vocaster-protocol/`, `crates/vocaster-transport/`, `crates/vocaster-reader/`, `crates/accessvocaster-core/`, `crates/accessvocaster-ffi/`.
- `apps/macos/`: Swift package and Xcode project settings, Info.plist, tests.
- `apps/windows/`: created when the Windows work starts.
- `fixtures/scenarios/` and `fixtures/frames/`: simulated device data.
- `packaging/macos/`: bundle script, linkage check, libusb build script, NOTICE inputs.
- `docs/protocol-facts.md`, `docs/evidence/`, `docs/decisions/` (the ADR moves here), `docs/hardware-matrix.md`, `docs/help/`.
- `LICENSE` (Apache-2.0, pending Jed's confirmation), `NOTICE`, `README.md`.
- Not committed: `inputs/`, the vendor register map, the diagnostics, any speech cache, build output.

Order of work for Sean: protocol crate and fixtures first, then core with the ported tests, then the reader and simulated transport, then the Mac front end, then packaging and CI, then hardware evidence.

## 12. Risks

1. Mute and unmute inside 100 ms depends on measured stages that are estimates today. Mitigation: measure early, with the null sink in CI and hardware once.
2. Rendering buffers with the system synthesiser may not work for every voice. Mitigation: fall back to the `say` command at cache build time, off the hot path; say in help which voices were tested.
3. Windows may have no safe transport. Mitigation: the gate, and the accepted Mac-only outcome.
4. The Rust and Swift C boundary adds build complexity. Mitigation: a small, versioned, generated header, and tests on both sides.
5. The VM may not load the Focusrite driver (section 10). Mitigation: check first.
6. Session-start commands are not read commands in the strict USB sense. Mitigation: Jed's written classification in the protocol facts document.

## 13. Open items for Jed, Simon and Tim

For Jed: classify the session-start commands; confirm libusb dynamic linking in a separate helper meets the LGPL; review CI permissions; confirm the clean-room rule for the Rust protocol crate.

For Simon and Carol: confirm that tone and speech starting together is intelligible for mute and unmute, or choose tone first.

For Tim (unnumbered, for Sonja to number):

- Is Bluetooth output excluded from the 100 ms target, and is gain measured from the end of its 180 ms settle? Recommended: yes to both, stated in help.
- Is macOS 13 acceptable as the minimum, given the login item API? Recommended: yes.
- Once the Windows driver check is done, are you content to choose between x64 emulation in the VM and a physical PC if there is no ARM driver?
