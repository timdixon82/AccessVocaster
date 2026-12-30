# Security review of pull request 5 (Jed)

Commit reviewed: 6d3c962 (feature/rust-core-crate). Reviewed in a temporary worktree, now to be removed.

## Verdict

Pass with two non-blocking notes.

## Checks against security-review.md sections 4 and 12

- Bounds-checked parser: pass. `decode` requires exact register length, uses `get`, range-checks every value. No unsafe code; forbid lines present in both crates. Short, long and empty data give Unknown (tested).
- Capability table: pass with note 1. Lookup is exact-identity override then default table. There is no nearest-version guess.
- Announce only validated fields: pass. Untested firmware reports only Confirmed fields. Out-of-range or missing gives Unknown. Policy maps Unknown mute to a "state unknown" view, never unmuted.
- Untested-firmware notice: pass. Once per identity, bounded list of 32, names the firmware, identity text only (parsed: max 32 bytes, UTF-8, no control characters).
- Fuzz targets: present for reply parser and capability lookup, with an untested-firmware assertion. CI builds them but does not run them (note 2).
- Linux-identifier grep: pass. Widened to scarlett2, struct scarlett, mixer_scarlett, case-insensitive, over crates and fuzz. My wider grep (alsa, sound/usb, mixer_, linux) found nothing.
- Clean-room: no Linux names, comments or struct layout found. Register names and table are project wording. Offsets are the three facts-page registers.
- Workflow: pass. `permissions: contents read`, `pull_request` only, checkout pinned by 40-character hash with `persist-credentials: false`, no cache, no event text in `run:`. cargo-deny installed with `--locked` at a pinned version. Toolchain pinned in rust-toolchain.toml. I did not verify the checkout hash against the upstream tag.
- Dependencies: core adds only vocaster-protocol. `cargo deny --locked check` result: advisories, bans, licences and sources ok.
- Tests: `cargo test --locked --all-targets` all pass. check-rust-rules.sh all PASS.

## Notes

1. Section 12 item 2 asks for no offsets outside a firmware-keyed table. The code applies the default table (1769 offsets) to untested firmware, limited to Confirmed fields (Host mute, gain, Enhance, selection). This follows Tim's decision not to tie the app to a firmware, and the notice tells the user. Residual risk R1 remains: Host mute could be misread on a reshaped layout. Accepted, provided the README says so. Guest mute is Unconfirmed, so it is Unknown on untested firmware.
2. Section 12 item 5 wants a short fuzz run in CI and a scheduled longer run. Deferred, as the workflow comment says. Record a follow-up task.

## Decision: libfuzzer-sys licence

Acceptable. The licence is "(MIT OR Apache-2.0) AND NCSA". NCSA is a permissive licence close to MIT and BSD, and it only needs the notice kept. The crate is confined to fuzz/, which has its own workspace and lockfile. It is not built into any release artefact. The root `cargo deny` does not scan fuzz/, so CI stays green. Do not add NCSA to the root allow list. If fuzz/ is ever deny-checked, give it its own deny config allowing NCSA, with a comment. Add libfuzzer-sys to NOTICE only if fuzz code is ever distributed.

## Follow-up task

<!-- TASK -->
- [ ] Add a short CI fuzz run and a scheduled longer fuzz run (section 12 item 5), with a fuzz-specific deny config allowing NCSA `priority:medium` `owner:sean` `from:jed-pr5` `tag:security`
<!-- /TASK -->

## Re-check of commit 5a43404 (Jed)

Verdict: pass.
- rust.yml: read-only contents permission, pull_request trigger only, checkout pinned by full hash with persist-credentials false, no secrets, no event text in run steps, concurrency set. Fuzz steps use only RUNNER_TEMP.
- Advisory: the rust job has no timeout-minutes (portable has 20). Add timeout-minutes: 30 in a later change.
- Uninstrumented blind fuzz for 60 seconds is acceptable as an interim. It must be replaced by instrumented fuzzing before release.
- check-rust-rules.sh: failures and cargo tree errors now set status 1. Minor: a grep error (exit 2) would read as PASS.
- packet.rs comment and README sentence: accurate, no security concern.
