# Test report: pull request 6 (reader helper), Carol

Branch: origin/feature/reader-helper at 8ebc9e8. Tested in a temporary worktree, now removed. No hardware touched.

Verdict: pass with two minor findings.

## Automated results

- cargo test --workspace: all pass. Core 18 unit, 7 baseline, 21 behaviour, 8 reader_lines, 1 scenarios, 9 supervisor. Protocol 40 and 3. Reader 13 machine, 7 process, 3 tree. Transport 14 rules. One doc test passes.
- cargo fmt --check: clean.
- cargo clippy --workspace --all-targets with warnings denied: clean.
- Python tests: 7 pass.
- scripts/check-rust-rules.sh: all PASS, including version alignment. scripts/test-check-rust-rules.sh: deliberate failures are caught (search error, version drift, driver identifier, missing forbid unsafe).
- scripts/hardware-test.sh --dry-run (sim reader, prompts auto-answered): all 12 steps ran, results recorded, no identifier in the result file, temporary results removed.

## Coverage of simulated scenarios

- Reconnect: unplug_replug scenario, machine test for unplug and replug, supervisor process-exit restart. Covered.
- Restart watchdog: heartbeat loss kills and restarts with one announcement. Covered.
- Three-failure cutoff: three malformed lines restart, two do not (supervisor); garbage replies stop reads (reader). Covered.
- Output loss: flush and single resume announcement; notice stays pending until spoken. Covered.
- Untrusted JSON: reader_lines tests, a line carrying tested is rejected. Covered (fuzz not run here).
- Rapid events: ten mute toggles in ten seconds, and ten rapid plug cycles with no leaked handle. Covered.
- Unknown never reads as unmuted: disconnect then unknown never announces unmuted; unknown mute says state unknown. Covered.

## Hardware guide review (docs/evidence/hardware-test-guide.md)

Good: keyboard only, plain language, expected results stated, Control and C stops with the result kept, no em dashes or en dashes found in the guide, script or README.

Findings:

1. Minor: the guide lists the 12 steps as one numbered list under a single heading, not one step per heading. The script itself prints one clearly labelled step at a time, so the live run is fine. Suggest H3 per step if the guide is meant to be read alone.
2. Minor: step 10 inverts the answer. The script asks "Did you hear or record any dropout?" and then "Did it match?", where y means no dropout. The guide says so, but the on-screen wording is confusing by ear. Suggest the script ask "Was it free of dropout?".
3. Note: in step 11 the "Reader restarted" line comes from the script, not the core supervisor. The guide says this honestly. Supervisor behaviour is covered only by the fake-launcher tests.
4. The guide says the script never writes to the device, but does not say in one line that aborting at any prompt is safe. Control and C is documented; add "safe to stop at any time" for reassurance.

## README and version

0.1.0 agrees in VERSION, macos/Info.plist (both keys), workspace Cargo version, manifest and README, and the check script enforces it. README states firmware 1769 as tested and other firmware as untested but still read, which matches Q27.

## Not verified

Release linkage check (scripts/check-reader-release.sh needs libusb), cargo deny, fuzz runs, CI workflow changes (Jed's Tier 2 review), and anything needing real hardware.

## Final verdict at 4f1d3ac

Verdict: pass. All four findings are fixed: one heading per step (H3, steps 1 to 12), step 10 now asks "Was the music and the recording free of any dropout, click or gap?", step 11 says the Reader restarted words come from the script, and the opening says it is safe to stop at any time with Control and C. The script prints the same safe-to-stop line. cargo test --workspace passes, including the new stalled transfer tests. Dry run completes with no identifier in the result file. Note: step 10 still follows with the generic "Did it match?" prompt, which now reads correctly as yes. Invalid reply is covered by the machine fault table test (no test is named invalid_reply).
