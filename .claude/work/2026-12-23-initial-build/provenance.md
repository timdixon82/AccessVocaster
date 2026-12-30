# Provenance and licensing review: AccessVocaster

Status: draft for Tim's decision (Q1) and Jed's review. Date: 2026-12-23. This is research, not legal advice. Tim should take legal advice if he wants certainty.

## Bottom line

- Recommend Apache License 2.0 for original code, subject to one check: Sean or Jed confirms that no expression was copied from the Linux driver. If copying is found, the USB transport must be rewritten or released as GPL-2.0-only.
- Do not put research/register-map.tsv, any diagnostics, the cached speech, the prototype bundle identifier or personal paths in the first public commit.
- libusb (LGPL 2.1 or later) is fine if linked in a way that lets users replace it.
- AccessCaster is design inspiration only. No code may be copied.

## Findings

### 1. Linux mixer_scarlett2.c

- Licence: the file header reads "SPDX-License-Identifier: GPL-2.0" (GPL version 2 only, no "or later"). Copyright holders include Geoffrey D. Bennett, Vladimir Sadovnikov and Christian Colglazier. The header says the protocol "was reverse engineered by looking at the communication" between Focusrite Control and a Scarlett 18i20. The header lists Vocaster One and Two as supported. Source: [mixer_scarlett2.c in the Linux kernel](https://github.com/torvalds/linux/blob/master/sound/usb/mixer_scarlett2.c). I read only the first part of the file.
- The prototype's `src/vocaster_usb.c` and three diagnostics say "Wire protocol and register positions derived from Linux mixer_scarlett2.c". The command numbers, request framing and register offsets are facts about how the device works. Facts and interoperability data are not protected by copyright, but the Linux author's code, comments and data tables are.
- Risk: "derived from" is ambiguous. If any code structure, names, comments or tables were transcribed, the result may be a derivative work of a GPL-2.0-only file. That would force the whole combined work to GPL-2.0-only, which also cannot be combined with GPLv3 code.
- Reading of the C file I did: it is compact, written in a different style, and uses its own helper names. I did not diff it against the Linux file. A proper check is needed.
- UK law: the Copyright, Designs and Patents Act 1988 allows a lawful user to observe, study and test a program's functioning (section 50BA), and decompile only where needed for interoperability (section 50B). Contract terms that try to prevent these acts are void (section 296A). Sources: [section 50BA](https://www.legislation.gov.uk/ukpga/1988/48/section/50BA) and [lawful-user provisions](https://www.legislation.gov.uk/ukpga/1988/48/part/I/chapter/III/crossheading/computer-programs-lawful-users). The summary of these sections comes from commentary, not a full read of the Act. Observation does not permit copying code.
- Action: Sean writes a short clean statement in `docs/` listing each protocol fact used and its source (Linux file, live observation on Tim's device, or both). Replace "derived from" in headers with "protocol facts cross-checked against the Linux driver; no code copied" only if true after the diff. Credit the Linux authors in `NOTICE` either way.

### 2. Register map file and diagnostics

- `research/register-map.tsv` holds field names, offsets, sizes and types decoded from the descriptor the device itself returns. The handover says it holds no live values or unique identifiers. I read the header and the first lines only: they show field names such as `bluetoothMAC` as a name with a size, not a value. Jed should scan the full file before any decision.
- The descriptor is Focusrite's firmware data. The names and layout are the vendor's expression to some degree, and I found no statement of redistribution rights. I could not verify a Focusrite licence for it. The handover already says to review this before committing it.
- Recommendation: keep the TSV and the full-descriptor retrieval tool (`read_device_map.c`) out of the public repository for now. Instead commit a short, hand-written capability table that lists only the fields the app uses, with offset, type, range and evidence status. The table is the minimum needed for interoperability and is easier to defend.
- `observe.c` and `read_matrix.c` also state they derive from the Linux file, and probe routing, mixer and meter data the product does not use. They are not user features. Keep them private, or move them later to a clearly labelled `tools/` folder after the derivation check and Jed's review.
- The register map for Tim's own unit is also useful to Linux developers. Offering a firmware-1769 note to the Linux driver project is a courteous option, not a requirement.

### 3. AccessCaster

- Licence: GPLv3. The README states "AccessCaster is free software, licensed under the GNU General Public License version 3". Source: [AccessCaster repository](https://github.com/ShaunPreece/AccessCaster).
- Use: ideas only (capability tables, one serialized transport, queue priority, safe output). Ideas and patterns are not protected. Code, text, file structure or user-guide wording are.
- Rule: no AccessCaster code, comments, strings or documentation may be copied or closely paraphrased. Contributors must not open it side by side while writing equivalent code. Credit it in the README as inspiration, with a link.
- Effect on licence choice: because nothing is copied, it does not force GPL on AccessCaster-style code.

### 4. libusb

- Licence: LGPL 2.1 or, at your option, any later version. Source: [libusb repository](https://github.com/libusb/libusb). The page did not state anything about static or dynamic linking, so the points below come from general LGPL terms and need Jed's confirmation.
- A permissively licensed app may use an LGPL library if users can replace the library with a modified version. Dynamic linking (a shared library inside the app bundle) is the simple way. Static linking needs object files or equivalent relink instructions.
- Obligations when bundling: ship the LGPL text and copyright notice, give the source or a written offer, and say where the library came from.
- The prototype currently links Homebrew libusb. Packaging moves it into the bundle. Jacob's choice of native core may remove libusb on one or both platforms; if so, this item changes.
- Windows: libusb normally needs the WinUSB driver bound to the device, which would displace the Focusrite driver. That is a technical blocker, not a licence one, and is out of scope per the brief.

### 5. Apple speech and voices

- I could not find the current macOS licence text on speech voices. Older macOS licences allowed use of System Voices "while running the Apple Software" and to create original content for personal, non-commercial use, and said no other use is permitted. Apple's VoiceOver Kit licence also bars distributing generated audio as sound files. Developer forum readings are interpretations, not Apple statements. Sources: [Apple macOS 10.12 licence](https://apple.com.cn/legal/sla/docs/macOS1012.pdf), [Apple developer forum thread on AVSpeechSynthesizer voices](https://developer.apple.com/forums/thread/812285), [VoiceOver Kit licence](https://apple.com/legal/sla/docs/VoiceOverKitSoftwareLicense.pdf).
- Conclusion: do not ship pre-rendered Apple speech files in the repository, the app or any release. Generate speech on the user's own Mac at install, first run or on demand, for that user's own use. Say in the help that voices come from the user's system.
- Prefer live speech through system speech APIs over cached files when latency allows. Tim should confirm that approach with a measured result.
- Tones: the app generates its own tones in code. Original works, so no third-party issue.
- SF Symbols: the prototype uses system symbol names such as `mic.badge.ellipsis`. I did not verify Apple's SF Symbols terms. They are understood to restrict use to Apple platforms and not allow use as logos or app icons. The Windows version cannot use them. Jed or Simon should check the terms and design own icons for the app icon and for Windows.

### 6. Names, identifiers and trademarks

- "Vocaster" and "Focusrite" are Focusrite's marks. Descriptive use ("for the Focusrite Vocaster Two") is normal, but the project name and icon must not suggest official status. Add "independent project, not made or endorsed by Focusrite" to the README and app. I did not research trademark law in depth; "AccessVocaster" as a name should be checked by Jed.
- The prototype bundle identifier `the old personal-domain bundle identifier` is Tim's personal domain. Decide whether it should stay in a public repository.

## Licence recommendation

Recommend Apache License 2.0 for original code, documentation under CC BY 4.0 or the same licence.

Reasons:

1. It is permissive, so blind users, charities and other developers can reuse it, and it works with LGPL libusb when dynamically linked.
2. It has an express patent grant and a clause protecting contributors, which MIT lacks.
3. It is compatible with GPLv3 for downstream users, and Tim keeps the freedom to choose later for his own code.
4. Notices are simple: one `LICENSE`, one `NOTICE`.

Alternatives:

- MIT: simpler text, no patent grant.
- GPL-2.0-only: use for the transport directory only if the derivation check finds copied Linux expression. This makes the project mixed-licence, which is harder to explain. Rewriting the transport clean is preferred.
- GPLv3: matches AccessCaster's community, but is incompatible with any GPL-2.0-only Linux material and with some distribution routes. Not recommended.

The decision belongs to Tim.

## What must stay out of the first public commit

1. `research/register-map.tsv` and the decoded full descriptor.
2. All of `diagnostics/`.
3. The `inputs/` folder and the zip (already git-ignored; confirm `.gitignore`).
4. Any cached or generated speech, `build/` output, or Apple voice audio.
5. `HANDOVER.md` as written: it holds personal paths (`~/Code/VocasterFeedback`), first-name references and the machine description. Rewrite as project history without personal detail.
6. The bundle identifier on Tim's personal domain, until Tim decides.
7. Any capture, log or fixture with real serial numbers, Bluetooth addresses, device names or user paths. Jed scans for these before the first commit.
8. Source header lines claiming "derived from" the Linux driver, until the derivation check settles the wording.

Safe in the first commit once reviewed: the C reader after the derivation check, the Python feedback model and tests, Swift UI code, build scripts, DESIGN.md (names AccessCaster as inspiration, with link), README, `LICENSE`, `NOTICE`.

## Required follow-up before the first commit

- Derivation check of `vocaster_usb.c` against the Linux file (Sean, with Jed).
- Secret and personal-data scan (Jed).
- Tim's decision on licence, name and bundle identifier.
