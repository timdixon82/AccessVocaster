# Step 3 brief: reader helper and libusb transport (for Sean)

Author: Jacob. Date: 2026-12-23. Tier 2. Inputs: `architecture.md` sections 3, 4, 6 and 7, `security-review.md` sections 2, 3, 4, 12 and 13, `step2-brief.md`, `conformance-pr5.md`, `answers.md` (Q27, Q28, Q29, Q30).

Note: I could not inspect `origin/main` while writing this. Confirm the step 1 and step 2 code (`vocaster-protocol`, `vocaster-transport`, `accessvocaster-core`) is where you expect before starting, and tell Jacob if a name below does not match.

## 1. Goal

Replace the prototype's C and libusb helper and the Python bridge with a Rust reader helper that reads the Vocaster over USB and feeds the core. Everything that can run without hardware must run against a simulated transport in CI.

## 2. Decisions

1. The reader is the only code that touches USB. It is a separate executable, `accessvocaster-reader`, in `crates/vocaster-reader/`. It is killable, runs as the logged-in user, and has no network code.
2. The first real transport is libusb through the `rusb` crate in system-library mode. Never enable the vendored or static feature. libusb is a dynamic library inside the app bundle (architecture section 8).
3. The core supervises the reader (spawn, watchdog, kill, restart). The reader never supervises itself.
4. The JSON line protocol in section 6 is the only contract between reader and core. Version 1. Do not widen it without telling Jacob.
5. No firmware lock. Untested firmware is a notice, not a stop (Q27, Q28).

## 3. Scope: the reader helper

### 3.1 Process rules (security-review section 2)

- Runs as the logged-in user. No root, no setuid, no daemon, no entitlement beyond `com.apple.security.device.usb` and only if testing shows it is needed.
- No network code. Add `cargo deny` bans for network crates (reqwest, hyper, tokio net features and similar) on the reader's dependency tree, and a test that fails if the reader tree gains one.
- Writes only to standard output (JSON lines) and standard error (fixed fault codes only). Opens no file except the USB device. The output type has no free-text field that can carry identifiers.
- Launched by the core by absolute path inside the bundle, derived from the main bundle path. Empty environment, no PATH lookup, path never taken from settings or the environment. In development and tests, the path is passed by the test harness, never read from the environment in a release build.
- The pipe is owned by the parent. No socket, no named pipe, no shared-folder file.
- `#![forbid(unsafe_code)]` stays. Any unsafe in `rusb` is a dependency matter, not project code.

### 3.2 Transport (`vocaster-transport`)

- `Transport` trait: open, control transfer, wait for notification (with timeout), close. Keep it small.
- `RusbTransport` (behind a feature that is on in the reader's release build) and `SimTransport` (behind the `sim` feature, never in the release bundle).
- Rules enforced in code, each with a test (architecture section 4):
  1. Open only a device whose vendor and product identifiers are on the capability table. Do not read or store serial number, Bluetooth address or device name from the USB descriptors. Use only the fields needed to match and the firmware descriptor number.
  2. Claim the vendor interface (interface 3) only. Never claim, detach, reset or alter interfaces 0 to 2. Never call device reset, set configuration, set alternate setting or detach kernel driver. Enumerate the interface by class (vendor specific) and endpoint (interrupt IN), and check it against the table; do not hard-code a firmware.
  3. Reject any control transfer whose request number or direction is not one of the known pair. Test with a forbidden command and a forbidden direction (security-review section 1, Amendment B).
  4. Every transfer has a timeout of at most one second.
  5. Reject a reply longer than the declared buffer and a reply with a nonzero error field. Do not retry a session-start command more than once per open (Amendment C).
  6. A busy claim returns the typed fault `busy`. Never force the claim. Backoff 1 s, 2 s, 5 s, then every 5 s.
  7. An untested firmware cannot widen the allow-list, the direction check or the timeout. Add the test (security-review section 12, item 7).
- Test that the helper binary links libusb dynamically (`otool -L`) and has no libusb symbols in its own code.

### 3.3 Read-only session-start commands

- The allow-list holds exactly three commands: two session-start commands and the read-data command. A closed enum, no numeric constructor, no fourth command.
- On open, send each session-start command once, validate the 84-byte reply for command 2, then start reading. Record Jed's classification ("initialise session, no setting change") in `docs/protocol-facts.md` with the evidence, if not already done. Jed signs that page.
- Help text and the README say "reads state and never changes a setting", never "read-only" alone.

### 3.4 Reading: notifications first, 25 ms poll fallback

- Wait on the interrupt IN endpoint. On a notification, read only the register groups the notification bits map to, using `RegisterId`.
- The mapping from notification bits to register groups comes from `docs/protocol-facts.md`. Where a group is not confirmed on hardware, poll that group every 25 ms.
- Detection is at most about 25 ms for a polled group. Stamp each snapshot with a monotonic time taken when the read completes.
- Serialise all transfers on one thread. No concurrent control transfers.
- Structural reply checks stay on every reply (frame length, sequence match, error field, value range and type, register on the allow-list). A reply that fails is dropped, never announced, and that field is `Unknown`. Repeated failures on one control stop reads of that control.
- Emit a snapshot only when something changed, plus one full snapshot after open. Emit a heartbeat at least every second.

### 3.5 Reader state machine

States: searching, opening, initialising, running, busy, fault. Untested firmware is a flag on running. A hot-plug event triggers a search; a one-second enumeration poll is the fallback. Any transfer error drops to searching and releases the claim. Ten rapid unplug and replug cycles must leave no leaked handle and no duplicate reader.

## 4. Scope: supervision and reconnect (in `accessvocaster-core`, plain Rust types, no C binding yet)

- `ReaderSupervisor`, with a process launcher trait so tests use a fake launcher and a virtual clock.
- Watchdog: three seconds without a heartbeat or any line, or process exit, means kill, start a new reader, and queue the "Reader restarted" announcement once.
- Restart backoff so a reader that dies at once is not respawned in a tight loop.
- Three malformed lines in a row means drop and restart (security-review section 2).
- On sleep the supervisor stops the reader and the reminder. On wake it starts the reader and the normal reconnect rules apply. The app speaks only if a state changed while asleep.
- Hub conflict: `busy` fault gives the plain-words text, spoken once, then at most every five minutes. The reader retries quietly.
- On disconnect or unknown state, the mute reminder stops at once.

## 5. Core reader-line parser (untrusted input)

- Bounded line length (4 KiB). Reject longer lines.
- Strict versioned schema. Reject unknown fields, unknown kinds and unknown versions.
- No panic on any input. Fuzz it (new cargo-fuzz target) as well as the protocol parser.
- Field values go through the same validation as the protocol parser. The core never trusts `tested` (see debt item 3 below).

## 6. Helper to front end JSON protocol, version 1 (stable)

One JSON object per line, UTF-8, newline terminated. Same shape as step 2 brief section 4, tightened:

- `{"v":1,"t":<monotonic_ms>,"kind":"snapshot","firmware":"<bounded id>","fields":{...}}`
- `{"v":1,"t":<monotonic_ms>,"kind":"fault","code":"not_found|busy|untested|invalid_reply|transfer_error|timeout"}`
- `{"v":1,"t":<monotonic_ms>,"kind":"heartbeat"}`

Changes from step 2: the `tested` field is removed from the line. The core derives it from `FirmwareId::is_tested` (see debt item 3). `fields` holds only fields the reader validated; a field it could not validate is the literal `"unknown"`, never absent and never a guess. `firmware` is the bounded form from `FirmwareId`. Every number is an integer; there are no floats and no free text.

Write the schema as a document, `docs/reader-protocol.md`, and as golden fixtures in `fixtures/reader-lines/` (valid, and each kind of invalid). The core and the reader both test against the same fixtures. The Swift front end will not read this protocol; it talks to the core API only.

## 7. Version alignment (Q30 B)

First public release is 0.1.0. Align the app `Info.plist` version, the README and the `VERSION` file to 0.1.0, and make sure the release tool's version agrees. Check with one grep or a small script and add it to `scripts/check-rust-rules.sh` or the doc checks so the three cannot drift again. The README states which firmware the app was tested with; the app is not tied to it (Q27).

## 8. Debt carried from step 2 (from `log.md` and `conformance-pr5.md`)

1. Rust CI job: add `timeout-minutes` to every Rust job.
2. `scripts/check-rust-rules.sh`: a grep or `cargo tree` error must be a FAIL, not read as PASS. Remove `2>/dev/null` from checks whose failure would hide a problem, and test the script with a deliberately failing check.
3. Core derives the tested flag itself from `FirmwareId::is_tested`. `ReaderMessage::Snapshot` loses its `tested: bool`. A line that carries `tested` is rejected as an unknown field.
4. A notice counts as seen only after it is spoken. Mark it done when the front end reports `announcement_done`, not when `Notices::observe` runs or when queued. If output is lost or the Mac is asleep at first sight, the notice stays pending. Add tests for both.
5. Fuzz: add the 60 second run per pull request and the scheduled longer run (conformance-pr5 debt 3). Include the new reader-line target.
6. Not step 3 but record: persist notified firmware identities in the settings blob at step 4; `accessvocaster-ffi` must not inherit `workspace.lints` at step 5.

## 9. What can be tested without hardware (simulated transport)

All of this runs in CI on hosted runners, with no USB and no audio:

- Protocol and parser: golden frames, truncated, overlong, out-of-range, wrong-sequence, error-code, garbage replies.
- Transport rules: forbidden command, forbidden direction, timeout, busy claim, interface choice, no reset or detach call (assert on a recording `SimTransport`).
- Reader state machine and backoff, with a virtual clock and scenario files in `fixtures/scenarios/` (connect, mute toggles, gain sweep, unplug, replug, ten rapid cycles, stalled transfer, garbage reply, busy claim).
- Notification and 25 ms poll scheduling, with simulated notifications.
- Supervisor: heartbeat loss, process exit, restart backoff, three malformed lines, sleep and wake, one "Reader restarted" announcement. Fake launcher and virtual clock.
- Reader-line parser: schema fixtures, line length cap, unknown fields, `tested` rejected, fuzz target.
- Reader process end to end with `sim`: spawn the test-build reader with a scenario, read its standard output, and check the core state.
- Release reader: no `sim` code (symbol or string check), `otool -L` lists only system libraries and `@rpath` or `@loader_path` entries, no `/opt/homebrew` or `/usr/local`, and the dependency tree has no network crate.
- Software-stage latency: scripted notification to the core's announcement call, limit 20 ms at the 99th percentile.
- Version alignment check (section 7).

## 10. What needs Tim's hardware

- `RusbTransport` against a real Vocaster: open, claim interface 3 only, session start, register reads, notification receipt.
- Which notification bits map to which register groups, where `docs/protocol-facts.md` says unconfirmed. Confirm or keep on the 25 ms poll.
- Mute, unmute, both gains, selection, Enhance, Auto Gain seen by the reader.
- Unplug and replug on the real bus; busy claim with Vocaster Hub open.
- Audio coexistence: play and record through the Vocaster while the reader runs, and across 100 open and close cycles, no dropout (architecture section 4).
- Whether `com.apple.security.device.usb` is needed (only matters once signed).
- Real notification and register latency (first three stages of the budget).
- The 24 hour soak on the real Mac (later step).

Evidence goes in `docs/evidence/`, with no serial number, Bluetooth address or device name. Jed scans it.

## 11. Hardware test script for Tim (keyboard and VoiceOver friendly)

Sean writes `scripts/hardware-test.sh` and `docs/evidence/hardware-test-guide.md`. The script is plain text prompts, one step at a time, each step waits for Return, reads the result aloud as text, and writes a result file with no identifiers. No colour, no menu, no mouse. Each prompt names the action, the expected text result, and asks "Did it match? Type y, n or s to skip, then Return."

Steps:

1. Close Vocaster Hub and any audio program that uses the Vocaster. Plug in the Vocaster. Press Return.
2. Script starts the reader. Expected text: "connected" and the firmware identity.
3. Press the mute button on microphone 1. Expected: "mic 1 muted" within a second. Press again. Expected: "mic 1 live".
4. Repeat for microphone 2.
5. Turn gain on microphone 1 up, then down, a few steps each. Expected: values change and settle.
6. Same for microphone 2.
7. Change the selection, then Enhance, then Auto Gain, if the unit has them. Skip with s if not.
8. Unplug the USB cable, wait five seconds. Expected: "disconnected", state unknown. Plug it back in. Expected: "connected" within five seconds.
9. Open Vocaster Hub. Expected: reader reports "busy" in plain words. Quit Hub. Expected: recovers within ten seconds.
10. Start playing music through the Vocaster and recording from it. Press Return to run 100 open and close cycles. Expected: no dropout heard or recorded. Type y or n.
11. Kill the reader process from the script prompt. Expected: "Reader restarted" once, within four seconds.
12. Script prints where the result file is and ends.

The script never writes to the device: it only starts the reader and reads its lines. Do not paste its output into a pull request without Jacob or Jed checking it for identifiers.

## 12. Acceptance

1. Reader builds with `RusbTransport` (release) and `SimTransport` (test), and the release has no `sim` code.
2. All section 9 tests pass in CI on the Mac runner. Protocol, core and supervisor tests also pass on the Windows runner; the reader may be Mac only.
3. `cargo fmt`, clippy with warnings denied, `cargo deny` (including network-crate bans), and `scripts/check-rust-rules.sh` pass.
4. `cargo tree` for core shows no audio or USB crate. `cargo tree` for the reader shows `rusb` in system-library mode and no network crate.
5. Debt items 1 to 5 closed. Version alignment check passes.
6. `docs/reader-protocol.md` and fixtures exist. Hardware test script and guide exist and run in a dry-run mode against `SimTransport`.
7. Clean-room grep still passes. Nothing from `inputs/` is committed.

## 13. Do not

- Add a write path, a fourth command or a numeric command constructor.
- Link libusb statically or enable `rusb` vendored.
- Add network code to the reader, a socket, or a file other than the USB device.
- Read the helper path from settings or the environment.
- Add to the core API or the JSON protocol without telling Jacob.
- Change `.github/workflows/` without Jed's Tier 2 review. The `timeout-minutes` and fuzz changes are such changes.
- Sign or notarise: Q29 defers it. Packaging proceeds unsigned.

## 14. Order of work

1. Debt items 1 and 2 (CI and script), then version alignment. Small, unblocks the rest.
2. Core: remove `tested` from `ReaderMessage`, notice done-after-spoken, reader-line parser with fixtures and fuzz target.
3. `SimTransport` and the transport rules, with tests.
4. Reader state machine and JSON output, end to end with `sim`.
5. Supervisor and reconnect.
6. `RusbTransport` and the release linkage checks.
7. Hardware script and guide, then Tim's run.
