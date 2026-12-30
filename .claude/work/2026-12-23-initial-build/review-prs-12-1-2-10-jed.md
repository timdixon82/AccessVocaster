# Security review: pull requests 12, 1, 2 and 10

Reviewer: Jed. Date: 2026-12-24. Tier 2.

## PR 12, template sync 1.16.4 to 1.16.7: REWORK

Blocking finding 1 (project setting regressed, OWASP A04 and A09, false-green scan):
.github/workflows/codeql.yml removes the branch that maps ci-archetype native-app to CodeQL language rust. That branch was added by PR 8 (project customisation). After this PR merges, the archetype step falls through to javascript for native-app, so CodeQL initialises with javascript on a Rust repository. The repo has no JavaScript worth scanning, so the scan is a false green. Fix: restore the elif for native-app giving rust in this PR (and record the customisation as a backport candidate with scripts/record-backport.sh so the next sync does not undo it again). .github/ci-archetype on main still holds native-app, so that file is intact.

Blocking finding 2 (merge conflict with PR 1): PR 12 pins html-validate 11.28.0 in ci-tools/lint-tools. PR 1 moves it to 11.29.0. Whichever merges second conflicts, and merging PR 12 first would leave the older version.

Checks that passed:
- codeql-action v4.39.6 pin 819595899d1cfe1cc8699600736abce75d59edb3 matches the upstream tag (annotated tag dereferenced).
- release-please-action v5.0.2 pin 668c1de704f17c706ec89857d41bc761a4835d9a matches the upstream tag.
- Workflow permissions in codeql.yml are unchanged (actions read, contents read, security-events write). release.yml change is the one-line hash bump only.
- settings.json: only additions. Four new deny rules for the plugin and claude.ai GitHub connector delete tools, and a wider hook matcher so merge tools on any GitHub-named connector go through the hook. No allow rule added, nothing removed.
- Hooks: command_gate.py adds detection of merges through gh api (REST merge paths, GraphQL merge mutations, method override, variable endpoints), asks rather than allows, and fails closed on unreadable quoting. pre-tool-use.sh adds is_mcp_merge, which always asks, and normalises connector names so the deny-list applies. The hard deny-list and redaction path are unchanged (redact.sh only gains the executable bit). Gate is strengthened, not weakened. Residual risk, already documented in the code: a push or merge hidden in a script, alias or variable is not seen, and this repo has no ruleset on main.
- scripts/record-backport.sh: priority allow-list, source field rejects shell metacharacters, values written with printf data arguments. Low note: description and note are not checked for newlines, so a value could forge extra list lines in the candidates file. Not exploitable beyond file content.
- ci-tools: semver 7.8.5 to 7.8.6 and html-validate 11.27.0 to 11.28.0, lock file integrity values consistent with registry.npmjs.org resolved URLs.
- CLAUDE.md: one new shell rule and project map lines. No secrets.

CI: all 13 checks pending at review time. Must be green after the fix.

Safe to merge now: NO. Safe after fix: yes, once codeql.yml keeps the rust mapping and CI is green.

## PR 1, html-validate 11.27.0 to 11.29.0: PASS WITH CONDITIONS

Change is limited to ci-tools/lint-tools package.json and lock file; dev-only linter. Checks: Pa11y and build failed, others passed. The Pa11y failure is a Chromium launch failure (Failed to launch the browser process), an environment problem not related to html-validate. The branch is old and predates the native-app archetype, so build and Pa11y may fail on stale base. Rebase with a Dependabot rebase comment and re-run. Conflicts with PR 12 (see above): decide the version once, preferably merge PR 1 after PR 12 is fixed and rebased.
Safe to merge: not yet. Needs a rebase and green CI. Risk of the bump itself is low.

## PR 2, github-actions group of four: PASS WITH CONDITIONS

Hashes verified against upstream tags:
- codeql-action v4.39.7: 536ab0cf61cdc964bbc218ac93b5274e7c297b2c matches (annotated tag dereferenced).
- upload-pages-artifact v5.0.1: 184611a949513b20f61dfa428290541c8711cfdf matches.
- release-please-action v5.0.3: 551209b7dd10cb61b2fbcdce28aa097d1e689759 matches.
No permissions blocks changed. Diff shows three distinct actions; the fourth update in the group is not in the diff beyond the repeated codeql init and analyze lines (init and analyze count as two). Flags: PR 2 pins codeql v4.39.7 and release-please v5.0.3, while PR 12 pins v4.39.6 and v5.0.2. Both touch the same lines, so they will conflict; merge PR 12 (fixed) first, then rebase PR 2 and it will then supply the newer pins. CI: Pa11y and build failed, same Chromium launch failure and stale base as PR 1; rest green.
Safe to merge: not yet. Needs a rebase after PR 12 and green CI.

## PR 10, axios 1.20.0 to 1.23.0: PASS WITH CONDITIONS

Dev-only transitive dependency in ci-tools/accessibility-tools lock file. Requires follow-redirects ^1.16.2 (raised) and drops proxy-from-env, which reduces the dependency surface. Integrity hash present, resolved from registry.npmjs.org. No install scripts added. CI: only the rust job failed, in vocaster-reader launcher test a_reader_whose_output_pipe_is_closed_exits_by_itself (exit 0 versus expected 1). That test is unrelated to a ci-tools lock file and looks like a timing flake or a pre-existing issue on Linux. No recent main runs of ci.yml were found to compare. Recommend re-running the job; if it fails again, Sean investigates the test separately.
Safe to merge: yes in security terms; wait for a green re-run of the rust job.

## PR 14

Dependabot github-actions group, 5 pins across 4 actions. PASS, safe to merge.

Hash check (tag resolved upstream, annotated tags dereferenced):
- shivammathur/setup-php 2.41.0 (tag has no v prefix): c91f2a26... matches.
- github/codeql-action v4.39.7: annotated tag dereferenced to 536ab0cf..., matches init and analyze.
- actions/upload-pages-artifact v5.0.1: 184611a9... matches.
- googleapis/release-please-action v5.0.3: 551209b7... matches.

Release notes:
- codeql-action 4.39.7 fixes GHSA-r4rr-x8p7-qv2x (token exposure from init) and bumps the CodeQL bundle to 2.27.7. Security-positive. No tools input is set here.
- setup-php 2.41.0 changes the update default to true and moves Ubuntu to the Sury repository. The step only runs if composer.json exists, and none does, so no effect today. Low risk.
- upload-pages-artifact 5.0.1 and release-please 5.0.3 are test, dependency and dist rebuild changes only.

Diff scope: one line per pin in ci.yml, codeql.yml, deploy.yml, release.yml. Permissions, triggers, secrets and run steps are unchanged. No new event text in run steps.
The diff does not touch actions/checkout, upload-artifact or the packaging workflow.
CodeQL: the native-app to rust mapping is intact on the PR branch codeql.yml (checked via the contents API). The local working copy is stale and lacks it, so main must be updated after merge.
CI: all 13 checks pass, including semgrep, trivy, gitleaks, dependency-review and rust.

## PR 15

Head bbc2e60, branch step-4e-followups. Verdict: pass, with two non-blocking notes.

### Security
Runner pin: analyze-swift uses macos-15 (Apple silicon), not macos-latest. Timeout 45 minutes.
Hash pins: checkout 3d3c42e5 matches tag v7.0.1. codeql-action 536ab0cf matches v4.39.7 after dereferencing the annotated tag. Both verified through the GitHub API.
Permissions: inherits the workflow level actions read, contents read, security-events write. That is the minimum CodeQL needs. persist-credentials is false on the new checkout.
Run steps: no event text or untrusted expressions. The archetype step reads only a repository file.
Triggers: push to main and weekly schedule only, no pull_request, so no fork or untrusted code runs. The job is gated on the repository being public, and its steps on ci-archetype native-app.
Rust job and the native-app to rust mapping are untouched.
Manual build: sh macos/build.sh needs no secrets. Network use is crates.io through cargo --locked, and the toolchain from rust-toolchain.toml. It ad-hoc signs with "-" and uses no identity. It builds only code on main.

### Intel removal
Compared origin/main to the branch. Changes in packaging/macos are comments and the READ-ME-FIRST wording only. The uname -m guards against ARCH in build-bundle.sh and build-libusb.sh remain. check-bundle.sh is not in the diff, so all nine checks are unchanged. build.sh now fixes target arm64-apple-macos13.0. InfoWindows.swift drops the arch conditional for a constant string. No Intel code path is left to check.

### Text accuracy
README, NOTICE, About and READ-ME-FIRST all say Apple silicon only, arm64, no Intel build. Consistent. No personal data.

### Notes (non-blocking)
1. The Swift job does not run on pull requests, so it is first exercised after merge. build.sh links libusb through pkg-config, which the macos-15 image may lack. If the first run fails, add a pinned libusb install step. Sean to watch the first run on main.
2. Job-level permissions are not narrowed. Acceptable, as the workflow level is already minimal.

### Architectural conformance (Jacob not dispatched)
Bundle layout is unchanged: Contents/MacOS, Contents/Helpers and Contents/Frameworks hold the same items, and no rpath or install name changes. The libusb install name stays @rpath/libusb-1.0.0.dylib. The change only narrows the supported architecture to arm64 and adds a read-only analysis job. It conforms.

CI at review: 12 of 14 checks pass. Mac app (Swift tests) and rust were pending.

## PR 16

Fix Swift CodeQL build tracing, head d2bbdb2. Verdict: pass, with one minor note.

### Checks
- No temporary lines remain. The final head has no pull_request or workflow_dispatch trigger (on: is push to main and weekly schedule only), no upload: never and no debug: true. The last commit removed them.
- The bash copy is made at RUNNER_TEMP, a per-job private directory on an ephemeral runner, not a world-writable path. It is run from that same path. No event text, input or user-controlled value is used in the run block (no github.event expressions).
- xcrun --find swiftc and --show-sdk-path read the runner toolchain only. SWIFTC, SWIFTFLAGS and SDKROOT are set inline for that one command, from fixed literals and xcrun output. Event text cannot reach them.
- build.sh: with SWIFTC and SWIFTFLAGS unset, swiftc defaults to swiftc and extra to empty. The quoted "$swiftc" expands to the same program, and the unquoted $extra expands to nothing, so the commands are identical in argument list. The unquoted $extra is intended word splitting of a fixed flag; no untrusted source sets it in CI.
- Packaging: rust.yml still calls sh macos/build.sh test and sh macos/build.sh, unchanged. Only codeql.yml and macos/build.sh are in the diff.
- Permissions (actions read, contents read, security-events write), all hash pins, the Rust analyze job and the native-app to rust mapping are untouched.
- -disable-bridging-pch appears only in the codeql.yml run line, passed through SWIFTFLAGS. It is not in build.sh defaults.
- No personal data in the diff. Commit trailers carry only a noreply address and a session link.

### Minor note
- The header comment in codeql.yml (line 26) still says sh macos/build.sh. Cosmetic; no action needed to merge.
- build.sh now runs under bash 3.2 (copied macOS bash) in CodeQL rather than sh. The script uses plain POSIX constructs, so no failure is expected.

### CI state and failure risk
At review: 9 of 14 checks pass (Pa11y and axe, Playwright, macos-15 core tests, build, dependency-review, gitleaks, lint, trivy). Pending: Disk image, Mac app Swift tests, windows-2025 core tests, reader on macOS, rust, semgrep. The CodeQL job does not run on a pull request, and the final head has not run on a main push. Reason to expect failure: none from the diff. The trial commits before the final one were the ones that proved tracing; the final commit only removed debug and trigger lines. Residual risk is that CodeQL tracing behaves differently without debug, which is unlikely. Confirm the first main push run of the CodeQL workflow after merge.

## PR 17

Reader recovery: signal handling and retry backoff, head 025cdd4. Verdict: pass, with three non-blocking findings. All 14 checks pass (including cargo-deny via rust, dependency-review, semgrep, trivy, gitleaks).

### Dependency
- signal-hook 0.4.6 and signal-hook-registry 1.4.9 are the long-standing crates by one maintainer, licensed MIT or Apache-2.0. errno 0.3.15 is MIT or Apache-2.0. All come from crates.io with checksums in the lock file.
- Cargo.lock adds only errno, signal-hook, signal-hook-registry, windows-link and windows-sys. The two Windows crates are Microsoft crates pulled by errno for the lock file's all-platform resolution; they are not compiled on macOS.
- The dependency is optional and enabled only by the rusb feature (dep:signal-hook). main.rs uses it only under cfg(feature = "rusb"). The sim and test builds do not carry it. No default features, so no mio, channel or iterator code.
- Why not unsafe: signal handlers need libc sigaction, which is unsafe, and the workspace forbids unsafe. signal-hook confines that to a small, widely reviewed crate whose flag handler only does an atomic store. Acceptable.

### Signal handling
- SIGINT and SIGTERM set an atomic flag. The loop checks it every step (idle sleeps are at most 50 ms), between register reads, and after each exchange. No further transfer starts once it is set. An exchange in hand ends within its 1 s bound; open() runs the whole session start first, so a stop during it can take a few seconds. Then shutdown() releases interface 3 through close(). No command is sent. Exit code 0 on stop, 1 if stdout breaks (shutdown still runs), 2 if registration fails.
- Finding 1 (low, non-blocking): a second signal only sets the same flag. There is no in-process hard exit. If libusb blocks past its timeout, the process cannot be stopped by SIGINT or SIGTERM again; only SIGKILL works. The app's own watchdog covers this (see finding 2). Recommended hardening: signal_hook::flag::register_conditional_shutdown on each signal before the flag registration, so a second signal exits at once.
- Finding 2 (medium, non-blocking, correctness): the app does not use this path. The launcher's ChildProcess::kill (crates/accessvocaster-core/src/launcher.rs) calls Child::kill, which is SIGKILL, after the 3 s supervisor watchdog or on drop. So the app still ends the reader mid-transfer, which is the likely cause of the stuck device. The comment in scripts/hardware-test.sh and the guide text say the script stops the reader "as the app does"; that is not true. The retry backoff is what actually helps the app. Recommend the launcher send SIGTERM, wait up to about 1.5 s, then SIGKILL. Needs a safe way to send a signal without unsafe (for example the kill command with an absolute path, no shell, pid from child.id()) or std only; Sean to design.

### Retry and backoff
- Waits are 1, 2, 4, 8 then 10 s, taken from a fixed table with min() on the index, so bounded and never a tight loop. Idle sleeps are at most 50 ms and heartbeats stay on time. NotFound still searches every 1 s (no transfer, only enumeration). Busy keeps its own 1, 2, 5 s table.
- Each retry calls Device::open, which releases any claim, claims interface 3 and runs the documented session start only. No transport, device or allow-list file is in the diff. The 1 s transfer bound and the 3 s watchdog are unchanged. The new test asserts one claim open at a time and opens equal closes plus one.
- Resets: fault_attempts returns to 0 on any successful open. A device that opens then fails repeatedly gets a 1 s retry each time, as before.
- Swift and core path: the reader prints the fault line once per run of the same code, as before this PR, then a heartbeat every second. The core treats a heartbeat as alive, so the 3 s watchdog does not fire. At start, Timeout maps to link Disconnected with unknown fields, so the user hears and sees "Vocaster not connected. Microphone state unknown." They are not left in silence. Finding 3 (low, non-blocking): there is no "not responding" wording; a stuck device reads as not connected, and after a mid-run drop the link stays Connected with unknown fields until a snapshot. Not a regression. A distinct message would be a product change for Tim to decide.

### Test script step 10
- stop_reader signals only "$reader_pid", guarded by a non-empty check, and the process is a child not yet waited, so the pid cannot be reused. TERM is always sent after the loop (the comment says "if needed"); on an exited but unwaited child that is harmless. The fault-count loop word-splits only output of grep for the pattern [a-z_]*, so no injection. The result file receives fault codes and counts only.

### Fixture
- stalled_transfer.expected: the second attempt now waits 2 s after the first failure (table 1 s, then 2 s), so the heartbeat at 3502 and the snapshot at 4534 follow from the new schedule. Legitimate and matches the new constant. Scenario tests pass in CI.

### Personal data
None in the diff, fixtures or guide text.

## PR 17 re-check (head c19661f)

Verdict: pass. Earlier findings 1 and 2 are closed. Nothing new is unsafe.

- ChildProcess::kill: try_wait first; SIGTERM is sent only if the child is still unreaped. An unreaped child (even an exited zombie) holds its pid, so a stale or reused pid cannot be signalled. If try_wait reaps it, terminate is skipped, and Child::kill is then a no-op. The pid comes only from our own Child.
- terminate: fixed path /bin/kill, no shell, env_clear, null stdio, pid is a formatted u32. No injection.
- Poll and fallback: 20 ms poll for 1.5 s, then SIGKILL, then wait always runs. No zombie. Drop calls kill, so it is idempotent.
- Main thread: worst case about 1.5 s block at quit when the reader ignores SIGTERM; typically milliseconds. Acceptable. Low: on a non-Unix target /bin/kill is absent, so the grace wait would be wasted; macOS is the shipped target.
- Reader signals: register_conditional_shutdown (exit code 1) is registered before the flag setter. First signal: flag false, so only the flag is set. Second signal: flag true, exits at once. Order is correct. Setup failure exits 2 with a fixed message. Relaxed ordering is adequate for a flag. No unsafe code added.
- tests/launcher_stop.rs: unix and feature gated, runs /bin/sh scripts only, signals only its own child. kill -0 sends no signal; a reused pid could at worst give a false test failure.
- Script comment: text only, no behaviour change. New dependency signal-hook 0.4 (no default features) passed dependency-review and trivy.
- CI: all checks pass except the "rust" job, still pending when checked. Merge should wait for it.

## PR 19 (head 6f66949)

Verdict: pass. No blocking findings. CI: all checks pass except three still pending when checked (rust, Mac app Swift tests, disk image); merge should wait for them.

- Write path: reset calls SettingsHub.set with one patch. The core validates it (4096 byte limit, ranges, notified_firmware empty text accepted), then persist calls SettingsStore.save: folder created 0700, temporary file created 0600, atomic rename. Load caps the file at 8192 bytes. No new write path. The new test checks mode 0600 and the size cap. A refusal changes nothing and the login item is left alone.
- Alert: NSAlert runModal; Cancel is the first (default, Escape) button, Reset is the second and marked destructive. Reset runs only on alertSecondButtonReturn. It cannot be reached without the user pressing that button. Menu item is disabled until the core starts.
- Login item: LoginItem uses SMAppService.mainApp only, unregister only when status is on or requires approval. Failure is reported in text, not hidden.
- Hotkeys: patch sets each hotkey key to 0 (unset); the hub observer calls hotkeys.apply, which unregisters through the existing registrar. No new event taps, no new permission, no new entitlement, no device write. The speech cache (PhraseCache) is not referenced.
- Untrusted input: none. The patch is a constant; no file, USB or network text reaches it.
- Root cause: confirmed by reading. welcome_seen exists only in the core settings text (settings.rs) and the settings file. FirstRun.launch reads hub.settings.welcomeSeen. LegacyOutputKey.migrate moves only outputUID. So a settings file left by an earlier build or run, with welcome_seen true, suppresses the welcome, and nothing else resets it. The claim holds.
- First-run fallback: showWelcome sets welcomeProblem when the window is not visible, and the menu then shows a text line pointing to Welcome. Low note: it checks the last info window; adequate.
- Docs: rm -r of ~/Library/Application\ Support/AccessVocaster is exactly scoped (one folder, no wildcard, no -f, no variable). The existing cache and defaults commands are unchanged and scoped to the app id.
- Personal data: none in code, tests or docs.
- Low, non-blocking: after a reset, the second alert (login item failure) shows before the welcome; fine.
