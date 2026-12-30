# Step 2 brief: core crate and parser (for Sean)

Author: Jacob. Date: 2026-12-23. Tier 2. Inputs: `architecture.md`, `conformance-pr4.md`, `security-review.md` section 12, `design.md` sections 6, 7 and 9, `requirements.md`.

Note: when I wrote this, `crates/` was not in the working tree on main. Confirm the step 1 code is where you expect before starting.

## 1. Decisions

1. Placement. The capability table and the snapshot parser live in `vocaster-protocol`, as architecture section 3 says. They are pure and need `RegisterId`. `accessvocaster-core` depends on protocol and holds the state model, event diff, policy, reminder and settings. The older step 2 plan that put them in core is withdrawn. Architecture needs no amendment.
2. `Request::read_data` becomes `pub(crate)`. The only public way to ask for a read is a `RegisterId` method, for example `Request::read_register(sequence, RegisterId)`. The 256-byte cap stays. `tests/properties.rs` moves inside the crate (unit tests) or uses `RegisterId`.
3. Capability table shape. One default table of registers: offset, length, type, range, evidence status (confirmed, unconfirmed). Optional per-firmware override entries only where hardware evidence shows a firmware differs. There is no "no entry" path: untested firmware uses the default table and announces only validated, confirmed fields. No nearest-version guess, no run-time inference. `TESTED_BCD_DEVICES` becomes the "tested with" list inside the table module.
4. The snapshot type has no field for serial number, Bluetooth address or device name. Enforced by type.
5. Core dependencies: protocol only. No audio, no USB, no wall-clock calls. An injected `Clock` trait from the first commit.
6. The reader (step 3) builds requests and feeds replies to protocol. Core never builds a `Request`.

## 2. Scope

Protocol crate additions:

- `RegisterId` enum, capability table, reply value range and type checks, register-id allow-list check.
- Bounds-checked snapshot parser: input bytes per register group plus `FirmwareStatus`, output `Snapshot`. Each field is `Known(value)` or `Unknown`. Short, long or out-of-range data gives `Unknown` for that field, never padding, truncation or a panic. No indexing outside checked slices, no unsafe.
- Firmware identity text: length-bounded, UTF-8 validated, not logged beyond the bounded form.
- `fixtures/frames/` with hand-built golden frames, no real identifiers.

Core crate (add to workspace members):

- State model: `Known`, `Unknown`, `Disconnected`. Unknown never equals unmuted.
- Event diff between two states: mute (per mic), gain (per mic), selection, Enhance (per mic), Auto Gain start and result, connection, reader restarted, output lost and resumed.
- Announcement policy per `design.md` section 6.2 priority rules: mute never dropped, rapid toggles collapse to the final state, gain settles 180 ms then replaces older gain, a mute interrupts non-mute speech, reminders suspended while anything plays.
- Mute-reminder policy: off by default, interval 5 to 120 s default 30, per microphone, stops on unmute, disconnect, unknown, output loss, sleep and quit.
- Untested-firmware notice: once per firmware identity, text names the firmware, stored by identity only, exposed as a flag on the announcement and a text line. The announce-only-validated rule still applies.
- Settings schema with ranges and defaults (core owns it, front end stores the blob).
- `fuzz/` with cargo-fuzz targets: reply parser, and capability lookup with firmware identity strings and reply lengths and contents. A table-driven test that every firmware not in the table yields only validated fields and no panic. Short fuzz in CI, longer scheduled run.
- Simulated fixtures: `fixtures/scenarios/` plain data timelines (connect, mute toggles, gain sweep, unplug, replug, garbage reply).

## 3. Layout

- `crates/vocaster-protocol/src/{registers.rs, capability.rs, snapshot.rs, firmware.rs}` plus existing files.
- `crates/accessvocaster-core/src/{clock.rs, state.rs, events.rs, policy.rs, reminder.rs, notice.rs, settings.rs, api.rs}`.
- `fuzz/` at the root, outside the stable workspace build.
- `fixtures/frames/`, `fixtures/scenarios/`.
- Port the seven Python tests one for one as the baseline into core, then delete them in the same pull request or the next.

## 4. Interface for step 3 and the Swift front end (keep small and stable)

Reader to core, versioned JSON lines, one object per line:

- `{"v":1,"t":<monotonic_ms>,"kind":"snapshot","firmware":"<bounded id>","tested":true|false,"fields":{...}}`
- `{"v":1,"t":...,"kind":"fault","code":"not_found|busy|untested|invalid_reply|transfer_error|timeout"}`
- `{"v":1,"t":...,"kind":"heartbeat"}`

Core API, plain Rust types (the C binding in step 5 wraps exactly these):

- `Core::new(clock, settings)`
- `Core::on_reader_message(msg) -> ()`
- `Core::on_output_state(OutputState)`, `Core::on_sleep()`, `Core::on_wake()`
- `Core::tick() -> ()` (timers run from the injected clock)
- `Core::next_announcement() -> Option<Announcement>` where `Announcement` is tone id, phrase key, fallback text, priority, supersede group
- `Core::announcement_done(id)`
- `Core::status_text() -> String` for the menu and on-demand status
- `Core::settings_json()` and `Core::apply_settings_json(&str) -> Result`

Do not add to this surface without telling Jacob.

## 5. Acceptance tests

1. Table-driven: every firmware not on the tested list yields only validated fields, no panic, and a single notice.
2. Parser: truncated, overlong, out-of-range, wrong-type and garbage input give `Unknown`, never a panic. Property tests run in CI.
3. Cargo-fuzz targets build and run 60 seconds in CI without a finding.
4. A type-level or compile-fail test shows the snapshot has no identifier fields, and a test that `read_data` is not public.
5. Ten mute toggles in ten seconds: one final announcement, correct state, no stale one.
6. Mute during gain playback: mute plays, gain does not delay it.
7. Gain settles 180 ms with a virtual clock; newer replaces older.
8. Reminder per mic, stops on disconnect, unknown and output loss.
9. Disconnect then unknown never announces unmuted.
10. Untested-firmware notice appears once per firmware identity and again for a different one.
11. Core builds with no audio or USB crates (`cargo tree` check).
12. Scenario fixtures replay in core with a virtual clock, with no real USB or audio.
13. `cargo fmt`, clippy with warnings denied, `cargo deny`, `scripts/check-rust-rules.sh` pass.
14. CI gains Mac and Windows runners for protocol and core, or the deviation is recorded.

Before the table is written, `docs/protocol-facts.md` must hold every register offset, length, type and range.

## 6. Doc notes from Carol (pull request 4)

1. README says "version 0.2" but the VERSION file reads 1.16.4. Check which is right and make them agree.
2. README Build and test section: add the Rust crates and how to run cargo test, fmt and clippy.
3. `docs/protocol-facts.md`: reword "Future code is written from this page" to present tense.
4. README says the app must be built. Tim wants a packaged install. Reword when step 6 lands, and note it now as pending. Also add a test that a non-zero padding reply is refused, or confirm the intent with Jacob.

## 7. Clean-room grep from Jed

The current grep covers only `scarlett2_`. Widen it in `scripts/check-rust-rules.sh` to also match `SCARLETT2` (upper case), Linux file names such as `mixer_scarlett2`, and struct and enum name patterns from that driver (`scarlett2_`, `SCARLETT2_`, `struct scarlett2`, `mixer_scarlett2.c`). Apply to `crates/` and `fuzz/`. `docs/protocol-facts.md` may still cite Linux files and lines as allowed. Other open advice, not step 2: weekly cargo audit, SBOM, `security.yml` path extension.

## 8. Do not

- Add a write path or widen the three-command allow-list.
- Let the future `accessvocaster-ffi` inherit `workspace.lints` (record for step 5).
- Commit anything from `inputs/`.
