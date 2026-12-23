# Derivation check and personal-data scan

Reviewer: Jed. Date: 2026-12-23. Not legal advice.

## Method

- Read all of inputs/src/vocaster_usb.c.
- Fetched the Linux file from the kernel.org mirror (10,203 lines, SPDX GPL-2.0, current master). GitHub raw was rate limited.
- Read the Linux packet, send, receive, init and get-data code (lines 2776 to 3002 and 9080 to 9138) and the Vocaster config set (lines 828 to 880).
- Compared the diagnostics by their headers and shared structure only. I did not read them line by line.
- Grepped all of inputs/ for personal data, secrets, addresses, paths and identifiers.

## Part 1: derivation

### Verdict

Apache-2.0 is safe for vocaster_usb.c. A GPL-2.0 transport is not needed. Condition: reword the header (below). Confidence is moderate to high; this is a code comparison, not a legal opinion.

### What matches (facts needed for interoperability)

- Vendor and product numbers, firmware number 1769, interface 3, interrupt endpoint.
- Command values 0, 2 and 0x00800000, and the control request numbers 2 and 3.
- The 16 byte header layout: command, size, sequence, error, pad.
- The init order: read 24 bytes, wait 20 ms, sequence 1, command 0, sequence 1, command 2 with 84 byte reply.
- The reply check, including the rule that a sent sequence of 1 may come back as 0.
- Register offsets 0x9c, 0x1be and similar values.

These are device facts. Copyright does not protect facts, numbers or a wire format needed to talk to the device. The same facts can be observed on the device itself.

### What does not match (expression)

- Different language and platform layer: libusb user space against kernel ALSA calls.
- Different names: u32, g32, command, read_register, snapshot, against scarlett2_usb_*, struct scarlett2_usb_packet and the SCARLETT2_ macros.
- Different structure: fixed byte offsets in a flat buffer, against a packed struct. Different flow: polls the interrupt endpoint in a loop, against a kernel completion with retry and backoff.
- No shared comments, no copied tables, no config-item tables, no notification tables, no autogain text tables.
- The prototype adds its own design: a command allow-list, firmware lock, read-only guard and JSON output.

Risk points, both low:

- Register positions such as 0x9c, 0x1be and the 0xbe read overlap Linux config items. Offsets are facts, but do not copy the Linux item table or naming if more registers are added.
- The "derived from" header is the main danger. It reads like an admission of derivation.

### Required actions

1. Replace the header in vocaster_usb.c with: "Protocol facts cross-checked against the Linux driver and live device observation. No code copied." Add the Linux authors to NOTICE as a courtesy credit.
2. Sean writes docs/protocol-facts.md: each fact used, its source (Linux read, device observation, or both).
3. Clean-room rule for future work: write from the facts document, not with the Linux file open. If a future feature needs a large Linux table, use the facts and observed values, not the table.
4. Add the Linux reference link to the README as a source of cross-checking, not as a base.

### Diagnostics

observe.c, read_device_map.c and read_matrix.c carry the same header and share the transport code. I judge them also non-copied on the shared parts, but I did not review their unique parts. They stay out of the first commit anyway (see Part 3).

## Part 2: personal data and secrets scan

No credentials, tokens, API keys, emails, phone numbers, serial numbers or MAC address values found. The register-map.tsv has the field name bluetoothMAC (name, offset and size only, no value). No captured logs or fixtures exist in inputs/.

Items that must not reach the public repo as written:

1. macos/Info.plist: bundle identifier the old personal-domain bundle identifier. Personal domain. Change, or Tim decides.
2. HANDOVER.md line 15: home path ~/Code/VocasterFeedback and a description of Tim's computer. Line 7 names Tim and the publishing rules.
3. HANDOVER.md line 26: /tmp build path, and the full-descriptor retrieval method.
4. README.md line 9, DESIGN.md lines 26, 63, 66 and 69: first-name references and the machine model ("the author's laptop", "Tim confirmed"). Remove or generalise. DESIGN.md also records Tim's device state and test notes.
5. src/MacApp.swift line 85: hard-coded /opt/homebrew/bin/python3. Not personal, but a fragility. Hand to Sean.
6. Header lines "derived from" in the four C files (Part 1).
7. research/register-map.tsv: vendor firmware descriptor, redistribution rights unverified. Hold back.
8. Generated speech and build output: build/ is already git-ignored. The speech cache uses Apple voices, which must not ship.

The Shaun Preece link and name in DESIGN.md are a public GitHub author credit. That is fine, since it is already public.

## Part 3: files safe for the first public commit

Safe after the edits in brackets:

- src/vocaster_usb.c (header reworded)
- src/feedback.py
- src/backend.py
- tests/test_feedback.py
- src/MacApp.swift (Homebrew path to be fixed by Sean; it is not a blocker for the licence)
- macos/build.sh (it bundles the speech cache; change to build speech on the user's machine)
- macos/create_cues.py (own tones, original)
- macos/create_speech.py (the script is fine; its output must not be committed)
- macos/Info.plist (after the bundle identifier is decided)
- .gitignore (add inputs/ and build/ if not already; the work-folder inputs/ is already ignored)
- README.md and DESIGN.md (after removing personal references)
- New: LICENSE, NOTICE, docs/protocol-facts.md

Hold out of the first commit:

- diagnostics/ (all three files)
- research/register-map.tsv
- HANDOVER.md (rewrite as project history without personal detail)
- Any build/, speech or .aiff files, and the zip

Check: before the commit, run Semgrep and a final grep for the personal strings above, and confirm git status shows nothing from inputs/.

## Questions for Tim

- Keep or change the bundle identifier? Recommended: a neutral identifier such as one tied to the GitHub project name.
- Are you content for the README and DESIGN.md to say "the author" in place of your name, and drop the machine model?
