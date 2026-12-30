# Conformance review: PR 13 (step 4d packaging)

Reviewer: Jacob. Verdict: conformance pass, with two documentation notes and one tracked item.

## Checked against

architecture.md section 8 and section 7 layer 8, adr-001-portable-core.md, step4-brief.md section 6. Files read: packaging/macos/build-bundle.sh, build-libusb.sh, check-bundle.sh, config.sh, .github/workflows/package-macos.yml, and the --print-status change in macos/Sources/main.swift. I did not read make-dmg.sh or libusb.lock in detail.

## Bundle layout, helper, rpath, linkage

- Layout matches section 8: Contents/MacOS/AccessVocaster, Contents/Helpers/accessvocaster-reader, Contents/Frameworks/libusb dylib. Check 6 asserts the exact file list, so nothing stray can ship.
- Helper is its own executable. libusb is linked only into the helper (rusb feature), never the app process. Matches section 4 and ADR-001 (core portable, platform code at the edge). The app links only the FFI static core and system frameworks.
- Rpath is @loader_path/../Frameworks, set on the helper at link time and asserted by check 1. libusb has install name @rpath/libusb-1.0.0.dylib. Correct for Helpers to Frameworks.
- Linkage rules match: check 1 (system, @rpath, @loader_path only, and every @rpath name must exist in Frameworks) and check 2 (no /opt/homebrew or /usr/local string in any file). Both fail the build. PKG_CONFIG_LIBDIR isolates the build from Homebrew, and the workflow installs Homebrew libusb as a decoy, which is the right proof (section 8, last rule).
- Pinned and checksummed libusb: download, SHA-256 check, fail on mismatch. Matches.
- Layer 8: release bundle no-device smoke and sim stage scenario are both in check 9. Check 3 covers no sim code in release. Matches.
- Arm64 only, labelled by constant ARCH, with a shortcut note. Matches the "never ship an untested slice unlabelled" rule.
- Ad-hoc signing inside out, no --deep, hardened runtime off pending Q29. Consistent with the brief.
- Workflow: read-only token, pull_request (not pull_request_target), pinned action hashes, no persisted credentials, no release or tag. Jed covers detail.

## --print-status

Safe. It is a local boolean read from CommandLine.arguments, and it prints the already-built StatusText label (fixed phrases and mic names) to stdout. No new input channel, no parsing, no new trust boundary. Swift still receives only core-formatted structs through the FFI; reader JSON stays inside the Rust core. Notes: the flag is in release builds by design (the smoke test runs the release app), so check 3 correctly does not treat it as test code. Mic names are user-visible labels, so the "no personal data" comment holds.

## Bundle identifier

Acceptable for now. config.sh holds the single constant, check 7 compares Info.plist to it, and it is neutral and project-named. The cache folder name is hardcoded in Swift (SpeechService.swift line 31) and in the privacy text (InfoWindows.swift line 31). Risk: the value changes after Tim decides, and the Swift strings drift silently. The macos/Info.plist also carries a copy, overwritten at build.

## Drift

1. Library file name is libusb-1.0.0.dylib; architecture.md says libusb-1.0.dylib. The versioned name is the real one. Update architecture.md section 8 text. Documentation only.
2. Duplicate identifier constants (config.sh, Info.plist, two Swift files). Tracked below.

<!-- TASK -->
- [ ] Add a check to check-bundle.sh (or a lint script) that fails if the bundle identifier string in macos/Sources differs from BUNDLE_ID in config.sh, or derive the cache folder from Bundle.main.bundleIdentifier; do before Tim sets the final identifier `priority:medium` `owner:sean` `from:jacob-pr13`
<!-- /TASK -->
