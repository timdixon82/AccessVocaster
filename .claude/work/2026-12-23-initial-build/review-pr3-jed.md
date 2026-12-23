# Jed review of pull request 3 (feature/initial-import)

Reviewer: Jed. Date: 2026-12-23. Tier 2. Not legal advice.

## Final verdict (2026-12-23)

Pass on the protocol-facts item. Line references 2776 to 3002 and 9080 to 9138 are present and match my record. I signed docs/protocol-facts.md in commit 4cae077 on feature/initial-import. Not merged. The personal-strings item is not rechecked here.

## Earlier verdict

Rework, small. The code and licence files pass. Two items must be settled before merge: personal strings in the work folder files that this pull request would publish to a public repository, and the missing Linux line references that I need before the protocol-facts page carries my signature.

## What I checked and found sound

- Excluded files absent: no diagnostics, no register-map.tsv or research folder, no original HANDOVER.md, no speech or .aiff files, no build output, no zip. Checked with the branch file list and a grep.
- Personal data in the product files: README.md, DESIGN.md, NOTICE, docs/protocol-facts.md, macos, src, tests contain no personal name, home path, /tmp path, machine model, email or serial number. The only "serial" hits are the word "serialized" and the privacy advice not to paste serial numbers.
- Bundle identifier is org.accessvocaster.app. The old personal-domain identifier is gone from product files.
- Headers: vocaster_usb.c uses the approved wording. No "derived from" text remains in product files (the one grep hit is a template comment in .gitignore).
- LICENSE is the Apache License 2.0 text. NOTICE is correct: Apache-2.0 statement, courtesy credit to the Linux driver authors, libusb LGPL-2.1 or later dynamic linking, trademark disclaimer. Open item for later, already in my must-do list: libusb version, licence text and source link must be added when a release bundles libusb.
- .gitignore is sound: inputs, diagnostics, research, speech, aiff, zip, p12, p8, cer, provisioning profiles, pycache, plus existing .env and build entries. Adequate.
- protocol-facts.md holds device facts only: identifiers, header layout, transport steps, three commands, three register reads, hand-written capability table. No Linux names, tables or code, and no vendor descriptor.
- The Homebrew path is gone from MacApp.swift. It now uses /usr/bin/python3 and /usr/bin/say with argument arrays, no shell.

## Findings

1. Medium, A09 and UK GDPR minimisation: the pull request includes 12 files under .claude/work/2026-12-23-initial-build/ (the local main branch is 10 commits ahead of origin, so they are new to the public repository). The repository is public. derivation-check.md and provenance.md quote the old personal-domain bundle identifier and the "the author's laptop" wording; questions.md and others use the owner's first name. The owner's name is public already, but the personal domain and machine model are the items we chose to remove from the product. Fix: Tim decides (Q for Sonja). Recommended option A: redact those strings in the two files, then merge. Option B: accept, since they appear only as "what was removed" notes.
2. Low: docs/protocol-facts.md says line numbers are "to be added by Jed". Signature block is blank. See next section.
3. Low, release gate: macos/build.sh copies build-time speech made with Apple system voices into the app bundle. Nothing is committed, so this is fine now. It must not be distributed. Already in derivation-check; keep it as a release-gate item.
4. Low, informational: DESIGN.md says a 4,009-byte descriptor "decoded successfully". It carries no content, so it is acceptable.

## Linux line references (exactly what to add)

I did not add them on the branch. I reviewed the kernel.org mirror copy of sound/usb/mixer_scarlett2.c, 10,203 lines, on 2026-12-23. My recorded ranges are:

- Packet, send, receive and get-data code: lines 2776 to 3002.
- Init and probe code that sends commands 0 and 2: lines 9080 to 9138.
- Vocaster configuration set: lines 828 to 880.

Line numbers on master drift, so I did not invent function-level numbers. Sean should replace the placeholder sentence with: "Linux driver, sound/usb/mixer_scarlett2.c as read on 2026-12-23 (10,203 lines): packet, send and receive code at lines 2776 to 3002; init sequence at lines 9080 to 9138. Line numbers are for that copy and will drift." Sean may also pin the kernel commit if he can fetch it. I will then fill the signature line.

## Session-start command classification

Signed off. Commands 0 and 2 are classified as "initialise session, no setting change". Basis: no payload naming a setting, the same pair sent at every Linux probe, and hardware observation with no setting change. Residual risk accepted: device-side sequence counters change. The page signature line stays blank until the line references above are added. Amendments A, B and C from security-review.md apply to the Rust crate. The C prototype already refuses any command other than 0, 2 and 0x00800000 and sends each session-start command once per connect.

## Merge conditions

1. Tim decides finding 1; apply the redaction if option A.
2. Sean adds the Linux line references; Jed signs.
3. Then I recommend merge. I have not merged.

## CI change verdict (2026-12-23)

Pass, with one minor note. Checked the diff of .github/ and src/backend.py against security-review.md section 4.

- Permissions: workflow default stays contents read. The new step adds none.
- Actions: the new step uses no action, only python3 -m unittest. Existing actions stay pinned by full hash.
- Token exposure: no secrets, no github.event text in run, no pull_request_target. The ci-archetype file holds one word, python-tool.
- nosemgrep: justified. It names one rule, covers one line, and the reason is stated (Python 3.7 or later). Popen uses an argument list, no shell.
- Minor, pre-existing, not in this diff: actions/checkout lacks persist-credentials: false (rule 4). Sean should add it.
- Not merged, not committed.
