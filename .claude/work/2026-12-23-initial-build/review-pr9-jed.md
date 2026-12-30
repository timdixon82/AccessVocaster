# Jed review: pull request 9 (step 4b audio)

Commit 9a72f51, branch feature/step-4b-audio. Reviewed against security-review.md sections 4, 12, 13 and the step 4 brief.

## Verdict

Pass, with no blocking issues. Four low findings and three notes for hardware or release testing.

## Evidence

- cargo test --locked --workspace: all suites pass, none fail.
- check-no-audio-files.sh on the tree: PASS. check-swift-audio-rules.sh: all PASS. Its test script: all PASS.
- Tracked files: no audio extensions, no opaque data files.
- No network API in macos/ (no URLSession, Network, http strings other than the plist DTD).
- No NSLog, print or logger calls in the Swift sources, so no device identifiers or speech text are logged.
- Swift tests were not run (CI Mac job only). No USB touched.

## Checks by area

1. No Apple speech in repo or artifacts: pass. Extension scan on repo and on the app bundle in CI. README states the rule. See L4 for a bypass in the scan.
2. Cache location and permissions: pass. User Caches folder, leaf folder 0700, files 0600, atomic write. Folder name is a hash of voice, rate, language and app version. No device identifiers. Other-key folders removed. Bounded at 64 MiB by oldest-first eviction. No network.
3. say path: pass. Fixed absolute path, empty environment, `-o` to a UUID file in a 0700 scratch folder, text on standard input with `-f -` so no text is read as an option, no shell. Rate is a clamped integer. Script check enforces `-o` and the single file.
4. AVSpeechSynthesizer path: pass. Uses `write`, returns buffers, never `speak`. Ten second timeout.
5. Text source: pass. Phrase catalog is a fixed table, tied to core wording by a Rust test. Live speech text comes from the core only. The firmware notice includes a firmware string, but it reaches say only through standard input, so it is safe.
6. Selected-output safety: pass. `AudioSink.start` requires a UID. EngineSink sets the output unit device before `engine.start` and throws on any failure. A missing saved device gives Lost, never the default. Configuration change restarts on the same UID only. The engine is stopped on a failed core. Script bans default-device lookups and NSSound, AVPlayer and similar. See N1.
7. Tones: pass. Generated in code (ToneBank). Peak capped.
8. Core changes: pass. The 30 second drop clears `playing_since` and drops only if the same id still plays. The interrupted notice returns to pending. `Chosen` clears the queue and announces nothing. Unknown FFI state values fail closed to Lost. Tests added for each.
9. AV_OUTPUT_CHOSEN = 3 added to the header and the FFI match. Consistent.
10. UserDefaults output choice: acceptable. See L3.
11. rust.yml: pass. `contents: read`, `pull_request` only, checkout pinned by hash with persist-credentials false, no github.event text in any run step, no cache restore. New steps run repository scripts only.
12. launcher.rs test: pass. The scenario is written under CARGO_TARGET_TMPDIR, no fixed shared path, no shell. Fixes a timing flake without weakening the assertion.

## Findings (all low)

- L1 PhraseCache.swift, `samples(for:)`: a cache file is read without a size cap or a peak clamp. A tampered or corrupt even-length file could use memory or play at full scale on the chosen output. Fix: reject files over a few MB and clamp decoded samples to ToneBank.peakCap. Needs same-user write access, so low. Also add a content hash (for example SHA-256 in the filename or a sidecar) if integrity matters.
- L2 SpeechRenderers.swift, SayFileSynthesiser: `waitUntilExit` has no timeout. A hung say blocks that queue and the cache build for good, and live fallback stalls. Writing to the pipe after say has exited can raise an Objective-C exception. Fix: use a terminate-after timer and `try?` on write (use `write(contentsOf:)`).
- L3 main.swift: the chosen device UID goes to the app's preferences file. A Bluetooth UID holds the device address. It is local only and never logged or sent, but it is a device identifier. Fix: add it to the README privacy and uninstall text (it does not list the preferences file or the Caches folder in an uninstall step). Section 13.5 needs both.
- L4 check-no-audio-files.sh prunes any folder named build, target or node_modules at any depth, so an audio file hidden in such a folder is missed in the repository check. Fix: prune only the top-level build and target. Also the say rule matches only the string `/usr/bin/say`; a Process launched another way (such as `/usr/bin/env`) is not caught. Consider flagging `Process(` outside SpeechRenderers.swift.

## Notes for testing

- N1 Manual check needed on real hardware, not done here: with the Vocaster as the default output and another device chosen, run Test announcement and confirm nothing is heard on the Vocaster, including during first-run cache build (both `write` and the say fallback). This is the one thing the scripts cannot prove.
- N2 Eviction removes the oldest files first, which are the mute and live phrases. If the catalog ever exceeds 64 MiB this will rebuild every launch. Current size is about 30 MiB by estimate; measure it.
- N3 Stale scratch files are only removed by the per-call defer. A crash leaves one file in the 0700 scratch folder. Harmless; clean the folder at prepare.

No security exception is needed.

## Re-check at d395149 (final verdict: PASS)

- L1 closed: 4 MiB size cap and samples clamped to ToneBank.peakCap.
- L2 closed: 15 s timeout with terminate, F_SETNOSIGPIPE, try? on write and close.
- L3 closed: README states the output identifier, preferences, Caches and Application Support removal.
- L4 closed: only top-level .git, target and build are pruned; nested build and target folders are caught (script test passes). The Process( outside SpeechRenderers suggestion remains optional.
- Latency probe: opt-in by argument, numbers only, stderr at quit, no network, no text or ids.
- Replay: flush saves the cut announcement, restart replays it once, handle and finish clear it. No loss or wrong replay found. Low note: a second flush with nothing playing clears a pending cut, which is the intended reset.
- rust.yml and .github unchanged since 9a72f51. cargo test all pass.
- N1 hardware check still outstanding.
