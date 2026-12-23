# Review of pull request 11 (step 4c), Jed

Commit c896dcf. Verdict: pass, with two low findings and no blockers.

## Evidence
- cargo test --locked: all suites pass.
- check-swift-audio-rules.sh and its test script: all PASS.
- Swift code read only. Not built or run. No USB hardware touched. No workflow files changed.

## Checks against security-review.md sections 4, 12, 13 and the step 4 brief
- Hotkeys: Hotkeys.swift uses Carbon RegisterEventHotKey only. No event tap, no global monitor, no Accessibility or Input Monitoring request. Actions are only speak status, reminder toggle and silence, and none reach the device. Hotkeys are unset by default. The core refuses combinations with no Command, Control or Option, refuses Control plus Option (the VoiceOver key), and refuses duplicates. Hotkeys are suspended while the recorder listens.
- Launch at login: SMAppService.mainApp only. register is called only from the settings check box toggle, so it is opt-in. State is read back from the system each time. Help text covers requires approval and unavailable.
- Settings file: Application Support/AccessVocaster/settings.json, folder 0700, file 0600, temp file then atomic rename, 8192 byte read cap. The core parser caps text at 4096 bytes, uses a flat grammar, rejects control characters and unknown escapes, enforces ranges and rate steps, and bounds voice (200 bytes), output id (256) and firmware list (32 entries). On any error nothing is applied. Unknown keys are ignored.
- Migration: the old UserDefaults key outputUID is read once, copied into the core only if the core has none, and removed in every case.
- Voice and rate: the voice never reaches say. It goes only to AVSpeechSynthesisVoice(identifier:). The say fallback uses an absolute path, an empty environment, text on standard input, and an integer words-per-minute clamped to 80 to 400. The cache folder name is a SHA-256 hash.
- First run: welcome window, then the output choice, then a test announcement and "Ready." Nothing plays until an output is chosen. Hotkeys and login item stay off.
- Phantom power switch: only the announce_phantom setting. It is reporting only and writes nothing to the device.
- Privacy notice is accurate: no network, with file locations, the Bluetooth address caveat and removal steps.

## Findings
1. Low (A05, rule gap): the new rules script misses the Swift spelling CGEvent.tapCreate. The pattern matches CGEventTap but not tapCreate. The test string includes the word CGEventTap, so the gap is not caught. Fix: add tapCreate and CGEventTapCreate to the pattern in scripts/check-swift-audio-rules.sh, with a test case of CGEvent.tapCreate alone. Also consider launchctl.
2. Low (A04): LegacyOutputKey.migrate deletes the old key even when hub.set fails, for example if the old value is over 256 bytes. The user then loses the saved output. This is unlikely and safe, because the app falls back to no output. Fix: check the return code, or document the choice.

Informational: launchUID reads the raw stored output id through the lenient Swift parser before the core has validated it. It is only compared with device ids, so there is no impact.

<!-- TASK -->
- [ ] Add CGEvent.tapCreate and CGEventTapCreate to the Accessibility pattern in check-swift-audio-rules.sh, with a test case `priority:low` `owner:sean` `from:jed-pr11` `tag:security`
<!-- /TASK -->

## Final re-check at commit 47aa816 (Jed)

Verdict: pass. Both earlier findings are fixed. No blockers.

- Finding 1 fixed: the pattern now includes CGEvent.tapCreate. A sample file holding only CGEvent.tapCreate(tap: .cghidEventTap) in a temporary folder fails the rule. The test script uses that string alone and passes.
- Finding 2 fixed: migrate deletes the old key only if it is empty, the core already has a choice, or hub.set returned 0. A test with a refusing core confirms the key is kept.
- New code read: recorder start and stop are guarded against repeats. Tab always passes through, so there is no keyboard trap. Plain Return and Space only restart listening. Stop also runs when the window loses key status or closes, so hotkeys resume. FirstRun.swift is pure state with no new capability. The Help menu item now opens the welcome window. No new permissions, processes, network or file writes.
- Note (info): setSuspended takes one flag shared by all recorders. Window resign stops them all, so no impact seen.
- Workflow files: none changed (no .github paths in the diff against main).
- cargo test --locked: all suites pass. Swift rules test script: all PASS. Swift not built or run.
