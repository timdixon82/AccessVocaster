# Test report: PR 13, step 4d unsigned disk image

Verdict: rework (minor, README text only). Scripts and CI pass.

## CI

All checks pass except `rust`, which was still pending when read. The disk image job ran all nine bundle checks (PASS 1 to 9, identifier placeholder NOTE) and produced AccessVocaster-0.1.0-arm64.dmg with SHA-256 f529201e8628c8694e393b67e24f5704f062fd174b37417b0274959258a8dc6a.

## Spec section 6 against the code

- check-bundle.sh covers all nine checks in 6.2. The networking list is closed and stated. Signing is checked inside-out and hardened runtime is rejected. Smoke test checks "not connected" and no leftover reader.
- Workflow: read-only permissions, actions pinned to full hashes, 7 day retention, upload only, no release or tag.
- make-dmg.sh: app, Applications link, text file pointing at README, .sha256 beside the dmg. No installer scripts.
- SECURITY.md has a private reporting route (GitHub private vulnerability reporting).
- shellcheck (warning level) on all five packaging scripts: clean.

## README findings

1. Headings: one H1, H2 only, no skipped levels. No em or en dashes in README or SECURITY.md. Plain language. Honest: "ad-hoc signed only, not notarised" and "not yet tested on a clean machine" both present.
2. Uninstall list is complete and the paths match Swift: settings.json in Application Support/AccessVocaster (SettingsStore.swift), Caches/org.accessvocaster.app (SpeechService.swift, includes scratch), login item via SMAppService.mainApp (LoginItem.swift). Matches the in-app text in InfoWindows.swift.
3. Checksum steps are correct (`shasum -a 256 <dmg>`, compare with the .sha256 text). Suggestion: add `shasum -a 256 -c` run in the same folder, which compares for the user and is easier by ear.
4. Step 3 (right-click Open) is likely wrong on macOS 15 and later, where Apple removed the Control-click override; Privacy and Security, Open Anyway is then the only route. The README should say this, and say the steps apply by macOS version. Needs checking on a real Mac. Also add the VoiceOver context menu keys (VO, Shift, M) next to "Control with Return".
5. Stale line 32 ("needs libusb ... relocatable build with a pinned libusb is planned") contradicts the new package. Reword to say it applies to building from source.
6. "Remove the app and its data" sits before "Install and first open". Move it after, so the order follows use.

## Not run

- `sh macos/build.sh test` and a local build-bundle plus check-bundle run: not run, because the worktree is read-only and the pinned libusb needs a network download. CI ran the same checks on macos-15.
- No Intel slice, no clean-machine test, no VoiceOver or JAWS pass on the dialogs.

## Release checklist, still open

- `rust` check pending.
- README fixes 4 to 6 above.
- Clean-machine test (Tim) and docs/evidence entry.
- Jed review of the workflow and the libusb.lock checksum against a second source.
- Bundle identifier is still a placeholder (Tim).
- Changelog entry and VoiceOver and JAWS evidence remain.

## Recommended specialist

screen-reader-lab on README "Install and first open" once fixed, for the Gatekeeper dialog wording on macOS 13, 14 and 15.
