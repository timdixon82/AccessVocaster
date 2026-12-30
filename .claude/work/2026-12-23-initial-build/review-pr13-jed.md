# Security review of PR 13 (step 4d, unsigned dmg), Jed

Verdict: rework (one blocker, small). Reviewed commit 0c80784. CI checks all passed except `rust`, still pending when read.

## 1. libusb.lock: pass

Version 1.0.30 and SHA-256 fea36f34...c6dbaf confirmed from two independent sources:
- The GitHub release API digest for libusb-1.0.30.tar.bz2 is the same value.
- I downloaded the tarball into a fresh folder and hashed it: same value. I imported the project KEYS file into an isolated keyring and verified the .asc: "Good signature" from the release manager. The signing subkey belongs to primary key fingerprint C681 8737 9B23 DE9E FC46 651E 2C80 FF56 C683 0A0E, which matches SIGNING_KEYS.txt. The key is not in my trust path, so this is unauthenticated beyond that file, but it agrees with the digest.

## 2. build-libusb.sh: pass, one note

- Download goes to a fresh mktemp folder with https and TLS 1.2 only, and the hash is compared before extraction. A mismatch exits 1 with both values shown. The temp folder is removed by a trap. The output folder must be empty.
- Note: "nothing run from the extracted tree" is not literally true. configure and make execute upstream code, which is unavoidable and acceptable because it only happens after the hash match. The build is out of tree.
- Low: build-bundle.sh reuses build/libusb if the dylib exists, without checking it against libusb.lock. Fine in CI (fresh runner); a stale local build could be reused after a version bump. Suggest writing the version into the folder and comparing.

## 3. Workflow: pass

- Both action hashes match upstream tags: checkout v7.0.1 is 3d3c42e5, upload-artifact v7.0.2 is cf430e03 (both commits, verified by API).
- permissions contents: read. No secrets. pull_request, not pull_request_target. persist-credentials false. No event text in any run step (github.workflow is used only in the concurrency key). Artifact has retention-days 7. No release, tag or draft.
- Low: `brew install` is unpinned (supply chain through Homebrew bottles). It only feeds build tools and a decoy, and check-bundle covers the output. Note for the signing step later.

## 4. check-bundle.sh: BLOCKER on check 9

B1. Check 9, first two parts, can pass by accident. The app starts with CoreStatus.startup, whose kind is notConnected (StatusText.swift line 28, applied at main.swift line 94). With --print-status the label "not connected" is printed on that first apply, before any reader exists. So the check passes even if the release reader never starts, crashes, or cannot load libusb. The "no reader left running" part then passes trivially because none was started. The release reader is never executed at all; only the separate sim test reader is. Fix: run the release helper itself once with no device (a mode that starts, loads libusb and exits 0 or prints its hello line), or wait in the smoke test until the reader's connection attempt has been reported, and require that the reader process was seen running before the app quit.

Lesser bypasses, should fix in the same change:
- M1. Silent pass if a tool is missing or fails: `strings` (check 2) and `otool` (checks 1 and 4) errors yield empty output, which reads as clean. Add a presence check of the tools, and treat a non-zero otool or strings exit as failure.
- M2. Check 1 allows any @loader_path prefix, including @loader_path/../../x. Allow only exact @loader_path/../Frameworks and the bundled library names.
- L1. Check 6 lists files and links only; an empty directory in the bundle is not caught.
- L2. Check 5 reads the first minos in the file only.

Checks 1 to 8 are otherwise present and fail with exit 1.

## 5. pipe2 override and --print-status: pass

- ac_cv_func_pipe2=no is set as a configure cache variable for that one command, only to avoid linking the newer pipe2 symbol. libusb then uses pipe plus fcntl. No security effect. Low: no check proves the symbol is absent. Suggest `nm -u` on the dylib for `_pipe2`.
- --print-status prints only the status label to stdout. The label can include a firmware version string, but not serial numbers or personal data. It has no other effect. A user can pass it; harmless.

## 6. Docs: one blocker-level licence gap

- README: first-open steps use right-click Open, then Open Anyway, and say not to disable Gatekeeper or strip quarantine. Pass. Uninstall points to the existing removal section. Pass. Low: "Control with Return" is unusual wording for a VoiceOver user; say "Control with Return or the VoiceOver menu command".
- SECURITY.md: private reporting route, scope, no personal data asked. Pass. Confirm private vulnerability reporting is enabled on the repository, or the text is wrong.
- B2. NOTICE LGPL text is accurate on version, source link, hash and replacement steps, but NOTICE and the licence text are not inside the dmg or the bundle (check 6 allows no extra file; READ-ME-FIRST.txt only links the README). LGPL 2.1 asks that a copy of the licence and notices accompany each distributed copy. Fix: put NOTICE and the libusb COPYING text in the disk image (outside the .app, so check 6 is unaffected), or add them to the bundle and update check 6. Must be done before any artifact goes to testers or release; I count it as a blocker for merge because the artifact is downloadable now.

## 7. Personal data and secrets: pass

No emails, tokens or names. The identifier is neutral and check 7 rejects names. The repository owner's public account appears in a URL only. gitleaks passed.

## Summary of required changes

1. B1: make smoke test 9 prove the release reader runs and loads the bundled libusb.
2. B2: ship NOTICE and licence text with the disk image.
3. Recommended: M1, M2, and the lows.

## Re-check at head 1b2204b

Verdict: pass. Worktree was at 1b2204b.

1. B1 closed. Check 9 runs the release reader: --version must exit 0 and print the reader name (so dyld loaded the bundled libusb), then a no-argument run must write a first line starting with a left brace. The app run needs pgrep to see the helper and the app to report not connected, and no reader may remain after quit. A reader that cannot load libusb, exits non-zero, or prints no JSON fails. Residual: pgrep matches by helper path, so a stale reader from an earlier run could be seen, but the after-quit check would then fail. Acceptable.
2. B2 closed. make-dmg.sh puts Licences/NOTICE.txt, libusb-COPYING.txt and libusb-source.txt outside the app. check-dmg.sh mounts the image and checks all three, plus the LGPL text and the source URL, and make-dmg.sh runs it.
3. Closed. Checks 1, 2 and 4 fail when otool, strings or nm fail, and a tool-presence check exits 1. Only the exact @loader_path libusb path is allowed. nm -u rejects _pipe2 on the reader and libusb.
4. Closed. Check 7 compares the plist identifier with BUNDLE_ID and checks both Swift files name it.
5. Closed. README gives first-open steps by macOS version, says not to disable Gatekeeper or strip quarantine, uses shasum -a 256 -c correctly, and has an uninstall pointer. The macOS 15 wording is flagged unverified, which is honest.

CI: rust check still pending. Every other check passes, including the disk image, the Mac app and the reader on macOS. Merge needs Tim's approval and the rust check to finish.
