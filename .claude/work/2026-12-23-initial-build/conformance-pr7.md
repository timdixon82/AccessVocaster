# Conformance review: pull request 7 (step 4a)

Author: Jacob. Reviewed from a read-only checkout, no build run. Verdict: pass, with fix-ups listed.

## Decisions

1. Added core API (`set_silenced`, `request_status_speech`, `request_test_announcement`, `status_view`, persisted firmware list): accept. All three actions were already in the step 4 brief section 1 item 7. `status_view` is the read side the brief's `get_status` needs. No new surface beyond the brief.
2. Hand-written header with a drift test instead of cbindgen: accept. The interface is 15 functions and 4 structs, so a generator adds a build tool and a dependency for little gain. The test reads the header and `lib.rs` as text. Condition: the test must fail when a function, constant or struct field exists on one side only. Architecture section 3 now says "hand written".
3. "None chosen" behaves like "output lost" in the core, with a separate `no_output_chosen` flag in the FFI status only: fine for 4a. No sound plays and nothing is spoken either way. Swift shows "no output" text. In 4b, "output returned" must not announce "Announcements resumed" when the user first picks an output: add that test.
4. Python bridge removal: complete. No project Python file remains (only the team hook script under `.claude/hooks`), no Homebrew or `/usr/local` path in `macos/` or `crates/`, and the workflow has no Python test step. `.github/ci-archetype` still says `python-tool`: stale, see debt.
5. Boundary rules conform: `unsafe` only in the FFI crate (checked by `check-rust-rules.sh`), `catch_unwind` on entry points, handle registry refuses null, stale and double free, callbacks run after the core reference ends, ABI version checked in Swift, `test-launcher` feature off by default, Swift owns one serial queue and a monotonic clock.

## Fix before merge

None blocking. If cheap: wrap `av_get_status` in `catch_unwind` (it is the one entry point without it, brief section 1 rule 3).

## Debt for 4b to 4d

1. `av_poll` should ignore a `now_ms` that goes backwards (ManualClock `set`).
2. Set `.github/ci-archetype` to a value that matches the project; check what the accessibility workflow does with it.
3. Drift test: add a negative test of the checker itself.
4. 4b: output-first-chosen must not speak "resumed" (decision 3).
5. Swift sleep and wake arrive on the main queue; confirm they hop to the core queue (`call` helper appears to), and add a test.
6. Jed: review `BundleLauncher` (brief section 3.1 item 2), as planned.
