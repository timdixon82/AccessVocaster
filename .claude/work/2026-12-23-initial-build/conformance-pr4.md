# Conformance review: pull request 4 (protocol crate, step 1)

Reviewer: Jacob. Date: 2026-12-23. Against: `architecture.md` and `adr-001-portable-core.md`. Source: the full diff of 1,005 lines.

## Verdict

Pass, with one conformance gap to close in step 2 and some debt. Nothing blocks merge.

## Conforms

1. Crate boundary. `vocaster-protocol` has no dependencies, no I/O, no clock, and `forbid(unsafe_code)`. Only `Vec` and `core::fmt` are used. Workspace members list only this crate, which matches the build order.
2. Allow-list. `Command` has three variants and no constructor from a number. `Request` can be built only through three constructors. `is_allowed_control_transfer` allows exactly three (type, request) pairs, and a test sweeps all 65,536 pairs.
3. Firmware policy. `check_device` matches vendor and product only. Any bcdDevice returns `Tested` or `Untested`, never a refusal. The facts page and README are amended to match. Structural reply checks run for every firmware.
4. Validation. `validate_reply` checks header length, command, error field, sequence (with the sent 1 returns 0 rule), declared size and exact total length. Property tests cover garbage, truncation and overlong input.
5. CI and policy files. Read-only token, pull_request trigger only, actions pinned by hash, clippy with warnings as errors, `cargo deny` with a network-crate ban list, licence allow-list as in architecture section 9.

## Gap

1. `Request::read_data(sequence, offset, length)` is public and accepts any offset up to 256 bytes. Architecture section 3 says a `RegisterId` enum is the only way to ask for a read, "so arbitrary offsets cannot be built". The 256-byte cap limits the damage, but the rule is not yet enforced by type. Step 2 must add `RegisterId` and make the raw constructor `pub(crate)`. `tests/properties.rs` calls the raw constructor from outside the crate, so those tests move inside the crate or switch to `RegisterId`.

## Debt

1. The tested list is a flat `TESTED_BCD_DEVICES` slice. Step 2 needs the table keyed by firmware (see below).
2. Not yet present, all expected in step 2: value range and type checks, register-id allow-list check on replies, per-control repeated-failure handling (the failure counting belongs in the reader or core), snapshot type with no identifier fields.
3. CI runs on Ubuntu only. Architecture section 9 asks for a Mac runner and a Windows runner for protocol and core. Add them when step 2 lands, or record the deviation.
4. Golden bytes are inline in tests. `fixtures/frames/` from section 11 does not exist yet. Acceptable now; create it when the snapshot parser needs real-shaped frames.
5. The ADR has not moved to `docs/decisions/` (section 11). Tier 0 housekeeping.
6. Not verified by me: toolchain 1.100.1, edition 2024 with resolver 3, cargo-deny 0.22.3 and the checkout action hash. CI passing is the evidence. If CI is green, treat them as fine.
7. `workspace.lints` sets `unsafe_code = "forbid"`. The future `accessvocaster-ffi` crate needs unsafe, so it must not inherit `[lints] workspace = true`. The check script already exempts that crate. Record this in step 5 so it is not "fixed" by mistake.
8. No nightly fuzz job yet (section 7, layer 2). Property tests use a hand-written generator, which is fine for now.

## What may block step 2

1. Placement mismatch. The step 2 plan puts the capability table and snapshot parser in the core crate. Architecture section 3 puts both in `vocaster-protocol`, and the core crate holds the state model, event detection, policy and settings. Decide before coding. Recommended: keep the table and parser in protocol, because they are pure and need `RegisterId`, and the state model in `accessvocaster-core`, which depends on protocol. If Sean prefers the plan as written, amend architecture section 3 first. The snapshot type must still have no serial, Bluetooth address or name field wherever it lives.
2. Capability table keyed by firmware. Architecture defines one table with a "tested with" list and evidence status per register, not per-firmware tables. A table keyed by firmware is a change. Recommended shape: one default table of registers with evidence status, plus an optional per-firmware override only where a firmware differs on hardware. Untested firmware uses the default table and announces only controls that pass validation. State this in the step 2 brief so untested firmware never falls into a "no entry" path that silently refuses it.
3. `Request` stays in protocol. The core must receive the parsed snapshot and `FirmwareStatus`, and must not build requests.
4. Add `accessvocaster-core` to `Cargo.toml` members, keep it free of audio and USB code, and give it an injected clock from the first commit.
5. `docs/protocol-facts.md` must hold every register offset, length, type and range before the table is written. Jed's classification of the session-start commands is still pending and gates the first transport, not step 2.
