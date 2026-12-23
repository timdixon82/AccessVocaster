# Test report: pull request 7, step 4a (Carol)

Commit tested: 37f8dce. Verdict: pass, with non-blocking findings.

## Commands run

- cargo test --workspace --locked: all pass (core 20 unit, baseline 7, behaviour 21, reader_lines 8, requests 4, supervisor 9, ffi 12, protocol 43, reader and transport suites).
- Launcher tests need the reader and rusb features (the default run filters 11 of 12): cargo test -p vocaster-reader --features vocaster-reader/rusb --test launcher gives 12 of 12 pass.
- cargo fmt --check: clean. cargo clippy --all-targets -D warnings: clean.
- scripts/check-rust-rules.sh and test-check-rust-rules.sh: all PASS.
- sh macos/build.sh test: "All Swift tests passed" (own worktree, removed afterwards).
- Not run: hardware, VoiceOver, the old app, the check-app-release run on a built bundle.

## Coverage of 4a

- Launcher: missing, symlink, non-executable, outside bundle, relative path, empty environment, no PATH, bounded stderr with fixed fault codes, kill on drop, reader exits on closed pipe. Good.
- Watchdog: silent reader killed and replaced after 3 s, garbage restarts, exit restarts, "Reader restarted." asserted. Good.
- FFI: version, header matches exports, null and unknown handles, double free, panic caught then failed, truncation, callback order, strings copied, callbacks cleared, silence. Good.
- Ported baseline: 7 tests in core/tests/baseline.rs; the 7 Python tests are deleted. Good.
- Notice persistence: persist only after spoken, not repeated after restart, repeated for a different firmware (core behaviour and requests tests). Swift store tests: round trip, 0600, 0700, atomic, oversize ignored.

## Findings (none blocking)

1. Silent no-ops in Swift (CoreBridge.swift). `try? store?.save` swallows a write failure, so the untested-firmware notice can repeat and settings are lost with no text. av_poll and the other call results are discarded with `_ =`. A stored settings file the core refuses is ignored with no text (design wants one line of text; due in 4c). After a failed start, "Speak status" stays enabled and does nothing. Suggest a status-line note on save failure and disabling the item in the failed state. Owner Sean.
2. Swift test gaps: no test of a failed start or a version mismatch path, no test that a panic reaches the status line as the internal error text, no test of save failure. The Rust FFI side covers the panic.
3. The menu shows an extra line with the last announcement (main.swift). It is not in design.md section 2 and can go stale (for example "not connected" after connecting). Either remove it or label it; Simon or Jacob to decide.
4. Info.plist still has CFBundleExecutable and CFBundleName as VocasterFeedback and "Vocaster Feedback", and build.sh, README and CI use the path .../MacOS/VocasterFeedback. VoiceOver and the Quit menu process name may use the old name. Rename in 4d or sooner.
5. .github/ci-archetype says python-tool and codeql.yml has Python handling, though no Python remains. Check that CodeQL still analyses Rust and Swift as intended (Jed).
6. design.md section 9 still has the out-of-date "Unsupported Vocaster" row (already a task for Simon).

## Menu text and VoiceOver by code reading

- Labels match design section 2 word for word, app name then state: no output, output lost, not connected, "Host muted, Guest live", paused, busy. Unknown reads "state unknown", never "live". Untested firmware adds "Firmware N untested." as in section 9.
- Status line text matches sections 2 and 9. Role is a status item button; label set on the button and the image, updated in place. Disabled lines are text items VoiceOver reads as dimmed, as the design states.
- Tooltip duplicates the label; harmless since the design does not rely on it.
- Menu has only Speak status and Quit in 4a; the full item order is 4c.
- Real VoiceOver not run: spot check by Tim remains advisable.

## README

True for 4a: Rust core and reader, no Python, no sound yet, ad-hoc signed. Command path uses the old VocasterFeedback name (finding 4). Not true yet: nothing found wrong.

## Accessibility specialists

Recommend screen-reader-lab on the status item and menu once 4c lands. No automated axe or Pa11y target exists in 4a (no web content).

## Re-test at 465ef9a (Carol)

Verdict: pass.

- cargo test --workspace --locked: all pass. sh macos/build.sh test: All Swift tests passed.
- Finding 1 fixed: save, poll, refused settings, version mismatch and failed start each add a disabled menu line, status first. Speak status is disabled after a failed start and reads "Speak status unavailable. AccessVocaster did not start."
- Finding 2: Swift tests now cover refused settings, version mismatch, no core, save failure and the speak title.
- Finding 3 fixed: the last-announcement line is gone (show is empty).
- Finding 4 fixed: Info.plist, build.sh and README use AccessVocaster; bundle identifier org.accessvocaster.app unchanged. Old name remains only in work notes.
- Not run: hardware, VoiceOver, old app.
