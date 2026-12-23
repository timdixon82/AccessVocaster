# Test report: pull request 5 (Carol)

Head 6d3c962, tested in a temporary worktree (removed afterwards). Verdict: pass with one disclosed deviation.

## Commands run
- cargo test --workspace: 84 passed, 0 failed (core 17 unit, 7 baseline, 16 behaviour, 1 scenario replay; protocol 40 unit, 3 frame, 1 doc test including the compile-fail).
- cargo fmt --check: clean. cargo clippy --all-targets -D warnings: clean.
- Python tests: 7 passed. check-rust-rules.sh: all four PASS. cargo deny: advisories, bans, licences, sources ok (one unused-licence warning).
- cargo tree: core depends on vocaster-protocol only (acceptance 11).

## Acceptance list
1 Untested firmware, confirmed fields only, single notice: pass (property test over random firmware text and data, plus behaviour notice tests). Note: random, not a literal table of named firmwares.
2 Parser bounds and malformed input: pass (short, long, missing, out-of-range tests; 20,000 random cases; frames tests).
3 Fuzz runs 60 s in CI: DEVIATION. CI builds the fuzz targets only. Disclosed in the pull request. Needs Tim or Jacob to accept and record. cargo-fuzz is not installed here, so I did not run it.
4 No identifier fields, read_data not public: pass (snapshot test, compile_fail doc test).
5 to 10: pass, each has a named test (ten toggles, mute during gain, 180 ms settle, per-mic reminder, disconnect then unknown never unmuted, notice once and again for another firmware).
11 pass. 12 pass (six scenario files replay with virtual clock). 13 pass. 14 pass (macos-15 and windows-2025 jobs).
Unknown never reads as unmuted: covered in state, policy and behaviour tests.
Fixtures: hand-built hex, no serials, addresses or names found by grep.

## Carol's four doc notes
1 Version: README now explains app 0.2 versus the template VERSION 1.16.4. Addressed.
2 Cargo commands in README Build and test: addressed.
3 "Future code" wording: gone. Addressed.
4 Packaged install noted as pending; non-zero padding intent recorded in a test (accepted, Jacob to confirm). Addressed.

## Docs and screen reader
Heading order is clean (one H1, then H2 and H3 only). No em or en dashes. Plain language. Claims are limited to tested firmware 1769, as Tim asked.

## Follow-ups
- Decision needed on acceptance 3 (fuzz run in CI).
- Python tests and src are still present; brief allows deleting in this pull request or the next.
