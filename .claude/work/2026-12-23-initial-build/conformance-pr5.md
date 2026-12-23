# Conformance review: pull request 5 (step 2)

Author: Jacob. Date: 2026-12-23. Tier 2. Checked against `architecture.md`, `adr-001-portable-core.md` and `step2-brief.md`. Source: the 3,934-line diff, read in the parts that carry architecture (protocol crate, core api, state, notice, CI, rust rules script, fuzz). Policy, reminder and settings internals and the test files were not read line by line; the brief's acceptance tests 5 to 9 rest on Carol's run.

## Verdict

Conforms, with two small fix-ups before merge and a debt list for step 3.

## Conformance points

1. Placement: capability table, snapshot parser and firmware identity are in `vocaster-protocol`. Core depends on protocol only, and the rules script now checks that with `cargo tree`. Conforms (brief decision 1, 5).
2. `Request::read_data` is `pub(crate)`. `read_register(sequence, RegisterId)` is the only public read. A compile-fail doc test proves it, and CI runs doc tests. Conforms (decision 2, acceptance 4).
3. One default table, empty override list, no nearest-version guess, untested firmware reports confirmed fields only. `decode` demands exact register length and checks range. Conforms (decision 3, acceptance 1 and 2).
4. The snapshot has no identifier field, and an exhaustive-destructuring test forces review if one is added. Conforms (decision 4).
5. No firmware lock. Untested is a notice, not a stop. Conforms to ADR items 9 and architecture section 4.1.
6. Core never builds a `Request`. Conforms (decision 6).
7. CI: Mac and Windows jobs run protocol and core tests. Conforms (acceptance 14).

## Decision 1: reply padding

Confirmed: leave padding unchecked, and add no check. Reasons: the facts page lists four required reply checks (command, sequence, size, error); architecture section 4.1 lists the structural checks and padding is not among them; a non-zero padding word cannot change what is parsed or announced, and a check would turn a harmless firmware difference into a refusal, which cuts against the no-firmware-lock decision. The register data itself is still length, range and type checked.

Condition: the test comment `reply_padding_is_not_checked` says "Jacob to confirm". Reword it to record this decision (conformance-pr5, decision 1) so it does not read as open.

## Decision 2: bounded FirmwareId and from_status

Accepted. `FirmwareId::parse` bounds untrusted text (1 to 32 bytes, UTF-8, no control characters). `from_status` gives the decimal form of the descriptor number, and `is_tested` compares text with `TESTED_BCD_DEVICES`, so there is one list and one meaning. Leading zeros and trailing spaces count as untested, which is the safe side. Only the bounded form is stored or shown. Conforms to the step 2 scope on firmware identity.

## Decision 3: before merge, or debt

Fix before merge (both small):

1. Reword the padding test comment, as above.
2. In `scripts/check-rust-rules.sh`, the core dependency check hides `cargo tree` errors with `2>/dev/null`. If `cargo tree` fails, the list is empty and the script prints PASS. Make a failed `cargo tree` a FAIL.

Debt for step 3 (record as tasks, none blocks merge):

1. `ReaderMessage::Snapshot` carries `tested: bool` beside the `FirmwareId`. The parser decides reportable fields from `FirmwareId::is_tested`, but the notice uses the flag. If they disagree the user is told the wrong thing. When step 3 adds the JSON reader, the core should derive the flag from the identity and ignore or reject a mismatching `tested` field in the line.
2. `Notices::observe` records a firmware as announced before `can_announce` is checked. If the output is lost or the Mac is asleep at first sight, the notice is marked done and never spoken. The status line still shows it. Record the notice as done only when queued.
3. Fuzz targets are built in CI but not run. Brief acceptance 3 asked for a 60-second run per pull request. This deviation is stated in the workflow header. Add the short run, and the scheduled longer run, in step 3 or the CI change after it.
4. Untested-firmware notice memory is in process only (see next section).
5. Step 5 items stay open: `accessvocaster-ffi` must not inherit `workspace.lints`.

## Untested-firmware notice kept in memory only

Acceptable for step 2, and a gap against the architecture. Architecture section 4.1 says the app "records that it has done so for that firmware", and the brief says "stored by identity only". With memory only, the notice repeats on every app start, which is noisy for a screen-reader user but safe: it errs toward telling the user, never toward silence. The right home is the settings blob, which the core owns. Add a bounded `notified_firmware` list (identity text, at most 32, same cap as now) to the schema in step 4 when the Swift front end stores the blob. Record this as a task for Sean. No ADR change is needed.

<!-- TASK -->
- [ ] Step 3: derive the tested flag from FirmwareId in core; record the untested notice only when queued; persist notified firmware identities in the settings blob `priority:medium` `owner:sean` `from:jacob-conformance-pr5`
<!-- /TASK -->
<!-- TASK -->
- [ ] Add the 60 second fuzz run per pull request and a scheduled longer fuzz run `priority:low` `owner:sean` `from:jacob-conformance-pr5`
<!-- /TASK -->
