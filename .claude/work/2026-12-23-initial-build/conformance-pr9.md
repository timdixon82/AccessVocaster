# Conformance review: pull request 9 (step 4b, audio)

Author: Jacob. Date: 2026-12-23. Read-only checkout, no shell, nothing run.

## Verdict

Conforms. Merge with the fix-ups in section 6. No ADR change.

## 1. Thirty-second drop of announcements never reported done

Accept. `PLAY_LIMIT_MS` in `api.rs` drops the playing announcement and frees the queue, and a pending notice stays pending. This is the safe direction: a hung sink or failed live speech cannot hold the queue. It stays in the core, so priority remains the core's job (architecture section 3). The player correctly does not report done when live speech yields no samples.

Note: 30 s is long for a muted-state change. Acceptable now. Debt for 4d: the drop should be logged as a count (no identifiers) so Tim's hardware run can see it.

## 2. AV_OUTPUT_CHOSEN in the header

Accept. It is a new value of the existing `av_on_output_state_changed` argument, not a new function, so the section 1 surface limit in step4-brief holds. It fixes a real fault: using AVAILABLE on a user choice would speak "Announcements resumed". Condition: the header must still match the generated output (the CI drift check), and the Rust enum and the Swift test at `macos/Tests/main.swift` line 289 must agree. Add the value to the API list in architecture section 3.

## 3. Output choice in UserDefaults

Acceptable debt, with a deadline: 4c. The value is only an output UID, with no personal data, and it is read at start and removed when the device is gone. 4c must move it into the core settings blob (brief section 5.1 item 3), migrate once, then delete the key. Record as a TASK.

## 4. toneAndSpeechTogether

Matches Q20 (answer A). One constant, default true, fallback is tone then speech, as architecture section 5 and brief section 4.1 item 6 require. The fallback path also checks `isCurrent` before the second play. Pass.

## 5. Latency evidence

Adequate for the CI gate, not for the 100 ms claim.

- Rust: 20 ms p99 on the software stages (`tests/latency.rs`), with a self-test that a slow sample fails. Meets architecture layer 6.
- Swift: callback to simulated sink under 5 ms p99, as brief item 9.
- Both exclude the engine, the output device and Bluetooth, so they prove nothing about the 100 ms target (Q10).

Hardware to measure (brief section 4.3), recorded in `docs/evidence/` with no identifiers:

1. Button press to first sound, wired and built-in output, tone and cached phrase.
2. Scheduled buffer to output, including the reported device latency.
3. Cold cache: tone plays at once and live speech follows.
4. Unplug the chosen output: nothing reaches the default output.
5. "Host live." and "Guest live." listen test (Q16), and tone with speech together (Q20).

## 6. Fix-ups and debt

Before merge:

1. Confirm the generated header matches `accessvocaster-ffi/src/lib.rs` for `AV_OUTPUT_CHOSEN`.
2. Confirm `scripts/check-swift-audio-rules.sh` covers the forbidden APIs in brief section 4.1 item 3 (it is present with a test script).
3. Add `AV_OUTPUT_CHOSEN` to architecture section 3.

Debt for 4c: move the output UID into core settings and delete the UserDefaults key.

Debt for 4d: dropped-announcement count in diagnostics, and the hardware latency evidence above.
