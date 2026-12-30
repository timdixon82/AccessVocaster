# Conformance review: pull request 3 (stage 1 import)

Reviewer: Jacob. Source: exported diff, 17 files, 1,294 lines. Checked against `architecture.md` and `adr-001-portable-core.md`.

## Verdict

Conforms as a stage-1 import. No must-not-import violation found. The deviations below are accepted, tracked debt, not failures.

## Must-not-import checks

1. Inputs, diagnostics, vendor register map: none tracked. `.gitignore` excludes `inputs/` and `diagnostics/`. Pass.
2. Serial numbers, Bluetooth addresses, device names: none found. The snapshot struct in `src/vocaster_usb.c` has no identifier field. The long number on diff line 120 (DESIGN.md) is a timing figure in prose, not an identifier. Pass.
3. Command allow-list: `command()` rejects anything except 0, 2 and 0x00800000. Pass.
4. Interface claim: only interface 3 is selected and claimed. No detach, reset, set-configuration or alternate-setting calls. Pass.
5. Firmware lock on VID 0x1235, PID 0x8217, bcdDevice 1769 before any read. Pass.
6. Transfers time out at 1000 ms (control) and 150 ms (interrupt). Pass.
7. Output: speech and cues are skipped if the chosen output UID is absent, with no default fallback. Pass.

## Tracked debt

1. Python bridge and state model (`src/backend.py`, `src/feedback.py`) instead of Rust core (ADR 1).
2. C reader runs as a child of the Python bridge. No heartbeat, watchdog or restart backoff (ADR 2, architecture section 6).
3. `/usr/bin/python3` hard-coded in `src/MacApp.swift`, and libusb from Homebrew. The relocatable-bundle linkage check would fail (section 8). README states this.
4. Fixed 60 ms poll, not notification-driven reads (ADR 7). Reads use raw offsets, not a `RegisterId` enum (ADR 8).
5. Reader exits 2 s retry loop with no typed fault codes. Output is JSON lines but unversioned.
6. Speech via `/usr/bin/say` into files, not in-memory buffers on a running engine. Playback uses `NSSound`. The 100 ms target is unproven.
7. Windows `Sleep` branch in the C file is untested and unchosen (section 4 gate).
8. Tests: `tests/test_feedback.py` is the Python baseline. Confirm all seven cases are present before the port.
9. CI: the Python-tool step only. No Rust, `cargo deny`, linkage or smoke checks yet.
10. LICENSE and NOTICE are present. Jed to confirm the Apache-2.0 position and the libusb notice.
