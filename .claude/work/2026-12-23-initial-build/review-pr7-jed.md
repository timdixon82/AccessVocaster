# Review of pull request 7 (step 4a): Jed

Date: 2026-12-23. Branch: feature/step-4a-ffi-launcher. Tier 2. Against security-review.md sections 4, 12, 13 and step4-brief.md.

## Verdict

Pass with one should-fix (F1) and four low items. No blocking security defect in the launcher, the C interface or the workflow change.

## Evidence

- cargo test --locked --workspace: all suites pass. Also run with --all-features for core, ffi and reader (includes the test-launcher tests): pass.
- bash scripts/check-rust-rules.sh: all PASS (unsafe only in accessvocaster-ffi, forbid(unsafe_code) in every other crate, deny(unsafe_op_in_unsafe_fn) in ffi, core depends only on vocaster-protocol, no network crate, no vendored libusb, versions agree).
- No USB hardware touched. Swift tests and the macOS build not run by me (CI job "app" does this).

## Launcher (crates/accessvocaster-core/src/launcher.rs)

Meets the brief.
- Path from current_exe, canonicalised, fixed to Contents/Helpers/accessvocaster-reader. Uses symlink_metadata (regular file, not a link), checks an execute bit, requires canonical equal to candidate, absolute, and under Contents. Fails closed outside a bundle (tested).
- Command: absolute path only, env_clear, stdin null, stdout and stderr piped, no shell. Release launch passes no arguments. Tests check empty environment and hostile PATH.
- Stderr accepted only as "fault: <code>" from a fixed list of eight; anything else becomes one malformed line. Lines capped at MAX_LINE_LEN plus one. Bounded channel (256).
- Kill and wait on drop; reader exits on broken pipe (tested).
- test-launcher is a feature, off in release. CI builds with it on and proves check-app-release.sh catches it. Good.

Low items:
- L1: reader_path_for does not check that the executable sits in a folder named MacOS under one named Contents. A stray binary elsewhere would look for ../Helpers beside it. Fails closed in practice; add the two name checks.
- L2: no check of owner or group/other write bits on the helper. Same-user threat only; accept, note for 4d signing.
- L3: check-app-release.sh header says it checks for Homebrew paths but the pattern list has none. Add /opt/homebrew and /usr/local for the app binary (step 4d will check the reader with otool).
- L4: a non-fault stderr line (for example a panic message) counts as malformed and three trigger a restart. Acceptable and intended.

## C interface (crates/accessvocaster-ffi/src/lib.rs)

Meets the brief.
- Every entry point except av_get_status goes through run(): live-handle registry (null, stale and double free refused), catch_unwind, then failed flag so all later calls return AV_ERR_FAILED. Callbacks are delivered after the core reference ends, inside a second catch_unwind, so a callback may call back without aliasing.
- Null and length: av_settings_get copies at most cap-1 bytes plus NUL, handles null buf and cap 0 (snprintf style). av_settings_set checks null and UTF-8, copies at once. av_get_status checks null out. Interior NULs stripped from strings. Callback table copied by value.
- Strings are borrowed for the callback only; Swift copies them. Header version tested against ABI_VERSION; a test compares the header's declared functions with lib.rs (replaces cbindgen drift check; acceptable). Swift refuses start on mismatch.
- Unsafe is confined to the ffi crate, each block has a safety comment, enforced by the rules script.
- av_get_status is not wrapped in catch_unwind. Its body cannot realistically panic, but the brief says every entry point. Low item L5: wrap it.
- Note: a freed handle address can be reused by a later av_new, so a stale pointer could match a new core. Contract says one owner on one queue (Swift does this). Accept.

## Notice persistence

- Location: Application Support/AccessVocaster/settings.json, folder created 0700, temp file 0600, atomic rename. Size cap 8192 on load. Good.
- Content: settings plus notified_firmware, limited to letters, digits, dot, dash, underscore, 32 characters, 32 entries, deduplicated; rejected otherwise. Firmware identity text only. No serial, no device name, no output UID yet. Meets section 12 item 6. Confirm on hardware (Q31) that the firmware string holds no serial number.
- The settings parser accepts a text value for one key only and refuses escapes and control characters. Fine.

### F1 (should fix before merge): notice is marked seen without being spoken

CoreBridge.receive(announcement:) calls av_on_announcement_done at once for every announcement, including the untested-firmware notice. The core then records the firmware as notified and the callback persists it. In 4a nothing is played, so the user never hears the notice, and it will never be spoken once audio arrives in 4b. This breaks the brief (3.1 item 5: persist only after it was spoken) and section 12 item 4 and risk R3 (user over-trusts the output). The text shows on the status line only while the firmware is current.
Fix: in 4a, do not call announcement_done for an announcement with untested_notice equal to 1 (or call it only when a real sink has played it). Add a test that no persist happens in 4a. Check the queue does not stall behind the notice; if it does, use the core's dropped path instead.

## Python bridge removal and CI

- Deleted: src/MacApp.swift, backend.py, feedback.py, vocaster_usb.c, tests/test_feedback.py, macos/create_*.py. The seven tests exist as crates/accessvocaster-core/tests/baseline.rs. build.sh has no Python or Homebrew path. README still tells builders to install libusb from Homebrew (documented, 4d replaces it).
- ci.yml: only the "Run unit tests (python-tool)" step is removed. Nothing else weakened.
- rust.yml new "app" job: pull_request only, workflow permissions contents: read, checkout pinned by full hash with persist-credentials false, no secrets, no artefact upload, no release. brew install libusb pkgconf is unpinned (same as the existing reader job); accepted until 4d pins libusb. Job is Mac runner time only.
- Swift code does not parse reader lines; it only uses the C interface. No network or socket code added.

## Open item: .github/ci-archetype (decision)

Facts:
- The file says python-tool. The repository now has no Python files and no HTML, CSS or JavaScript.
- ci.yml has a step that fails when there is no package.json or composer.json unless the archetype is static-content, python-tool or wordpress-theme. An unknown value such as rust-app would fail CI.
- With python-tool, ci.yml still sets up Python and runs compileall (passes on an empty tree, wastes a minute, and is misleading). accessibility.yml, lint.yml and codeql.yml skip their web steps through the same value. codeql.yml maps python-tool to language python, which analyses nothing.

Recommendation:
1. Short term, for this pull request: leave the value as python-tool. Changing it alone breaks ci.yml. Add a one-line comment in the follow-up task, not in this PR.
2. Follow-up pull request (Tier 2, mine to review, under a task for Sean): add a new archetype value native-app. In each of ci.yml, accessibility.yml, lint.yml and codeql.yml, treat it exactly like python-tool for the web skips and the manifest check, but with no Python setup, no compileall, and no Python CodeQL language. Make the match exact string equality, as now, with a log-only step that says why the web checks are skipped and that the native app is covered by rust.yml and Carol's Swift accessibility-tree tests.
3. This does not weaken the web accessibility skip. The skip already exists for python-tool and is keyed on the same exact-match file. There is no web surface to scan (verified: no HTML, CSS or JavaScript tracked). Anyone who can edit ci-archetype can already choose python-tool, so the new value adds no new bypass. Safeguard to add: if any tracked .html, .css or .js file (outside fuzz, target and .claude) exists while the archetype is native-app, the accessibility job must fail rather than skip. That makes the skip conditional on the facts and is stronger than today.
4. Sean's note: template sync may overwrite the workflows; record the archetype in the project exceptions or the sync allow list so the change survives.

## Other

- Not reviewed here: the step 3 fix-before-merge items (whole-exchange timeout, invalid_reply, protocol-facts sentence). Sonja should confirm they are on main or in this branch.
- check-app-release.sh and the "app" job do not yet check the bundle with otool (4d scope).

<!-- TASK -->
- [ ] Add native-app CI archetype in ci.yml, accessibility.yml, lint.yml, codeql.yml with exact match, no Python steps, and a fail-if-web-files guard; then change .github/ci-archetype `priority:medium` `owner:sean` `from:jed-pr7` `tag:security`
<!-- /TASK -->
<!-- TASK -->
- [ ] Fix F1 in PR 7: do not mark the untested-firmware notice done in 4a; add L1, L3, L5 hardening `priority:high` `owner:sean` `from:jed-pr7` `tag:security`
<!-- /TASK -->

## Final verdict at 465ef9a (re-check)

Pass. F1 fixed: CoreBridge.completesAtOnce skips the untested notice, with Swift tests (not run by me; CI app job runs them). L1 fixed (MacOS and Contents name checks). L3 fixed (Homebrew library paths added). L5 fixed (catch_unwind in av_get_status). rust.yml executable rename is consistent with build.sh and Info.plist; no VocasterFeedback references remain. cargo test --locked --workspace: all pass. Residual: queue behind the unspoken notice not tested; revisit in 4b when audio lands.
