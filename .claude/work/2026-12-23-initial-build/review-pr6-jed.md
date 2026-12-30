# Security review: pull request 6 (reader helper)

Reviewer: Jed. Date: 2026-12-23. Branch: origin/feature/reader-helper at 8ebc9e8. Reviewed in a temporary worktree (removed). Tier 2.

## Verdict

Pass with conditions. No blocking findings. Three small fixes to make before merge or in the same branch, and four gates carried to step 4.

Evidence: cargo test --locked on vocaster-protocol, accessvocaster-core, vocaster-transport and vocaster-reader, all targets: every result ok, no failures. This includes the reader tree test (no network crate, no vendored or static feature). No real USB was touched. The rusb feature and the release script were read, not run.

## Control transfer parameters (confirmed)

Sean's wValue 0 and wIndex 3 are correct. Source: Linux kernel sound/usb/mixer_scarlett2.c on master, 10,203 lines (the same file the facts page cites).

- Lines 2846 to 2853, scarlett2_usb_tx: request 2, type class, interface recipient, direction out (0x21), wValue 0, wIndex the interface number.
- Lines 2855 to 2862, scarlett2_usb_rx: same with direction in (0xA1), wValue 0, wIndex the interface number.
- Lines 2925 to 2927: the reply read uses request 3.
- Lines 9092 to 9095: the start-up read uses request 0 and a 24-byte buffer, same wValue and wIndex.
- Lines 9022 to 9035: the interface number comes from the first interface of class 255 that has at least one endpoint. On a Vocaster Two that is interface 3, matching the facts page. The driver does not hard-code 3; this project does, and also requires an interrupt-in endpoint. That is stricter and fine.

Fix needed (Sean, on the branch): add to docs/protocol-facts.md, in the transfers table near line 40, a row or note: "wValue is 0 and wIndex is the control interface number (3) on every transfer, including the start-up read. Linux driver: mixer_scarlett2.c lines 2846 to 2862, 2925 to 2927 and 9092 to 9095 as read 2026-12-23; interface found at lines 9022 to 9035. Source: Linux." Remove the "assumption" wording from docs/evidence/hardware-test-guide.md ("Things the hardware must settle", first bullet) once added. I will sign the page after the change.

## Reader helper privileges (section 2)

- Unprivileged, no network: pass. No setuid or daemon code. deny.toml now has all-features = true, so the optional rusb tree is under the bans, and tree.rs fails if a banned crate appears.
- Output: pass. Hand-written output type with no free-text field; fault codes are fixed words; firmware text is bounded. stderr gets fixed codes only. forbid(unsafe_code) on reader and transport.
- Opens no file except USB: pass. The only other file read is --scenario, behind the sim feature. The release script confirms the release refuses --scenario.
- Absolute in-bundle launch, empty environment: not verifiable in this pull request. Only the ReaderLauncher trait exists. The tests use env_clear (process.rs) but there is no real launcher. Gate for step 4: the launcher uses the absolute path from the main bundle, env_clear, no PATH lookup, and a test that the path is not taken from settings or the environment.
- Untrusted JSON: pass. Bounded, versioned, strict parser with 40-odd golden fixtures (duplicate key, escape, deep nesting, huge number, not UTF-8) and a fuzz target seeded from them.

## rusb and LGPL (section 3)

- rusb 0.9.4 with default-features = false, no vendored feature; check-rust-rules.sh and tree.rs both fail if vendored appears. Pass.
- Residual risk (Low): libusb1-sys 0.7.0 build.rs (line 221) silently compiles a bundled libusb if pkg-config cannot find the system one. A missing system library would then give a static link without any feature flag. check-reader-release.sh catches this (nm shows defined libusb symbols, otool paths), and CI runs it, so the risk is covered. Keep that script as a required release gate.
- Gate for step 4 (unchanged from section 3): check-reader-release.sh copies whatever libusb Homebrew provides into Frameworks. Section 3 and section 13 item 6 require a pinned tarball with a recorded SHA-256 and NOTICE entry for the shipped dylib. Fine for staging and the hardware test; not acceptable for a distributed build.
- Ad-hoc codesign in the script matches Q29. No disable-library-validation anywhere. Pass.

## Transport rules (sections 1 and 12)

- Vendor interface only: pass. Claims interface 3, requires class 255 and an interrupt-in endpoint, enumerates from the device descriptor only (no string descriptors, so no serial number or name). No reset, set-configuration, alternate setting or driver detach exists in the trait or the code.
- No audio interface claim: pass. Device::start refuses any interface other than 3 and class other than 255.
- Allow-list closure: pass. Command is a closed three-variant enum with no numeric constructor. check_transfer allows only (0x21,2), (0xA1,3), (0xA1,0), and a timeout of at most one second; it runs in Device and again in the rusb transport. Replies longer than the declared buffer are refused, as are nonzero error fields (validate_reply). Each session-start command is sent once per open (SessionStartRepeated).
- Read-only session start: pass. One 24-byte read, 20 ms pause, command 0, command 2, then only read-data. Matches the facts page and section 1.
- Finding F1 (Low, A04 insecure design): Transport::control_out is a public trait method. The type and request are gated, but the payload is not checked there; the closure of commands relies on callers going through Device. Within this workspace only Device calls it. Fix: add a one-line note to the trait and RusbTransport docs that the payload gate lives in Device, and keep the test that Device is the only caller. No code change needed now.
- Three-failure register cutoff: pass. MAX_BAD_REPLIES = 3 consecutive invalid replies disable that register, the group becomes unknown, and unknown is never reported as unmuted. Transfer errors drop the claim and re-search. Busy backs off 1, 2, then 5 seconds and is never forced.
- Bounds: wait_notification indexes four bytes only after n >= 4 on a buffer of at least four. No panic path found.

## Supervisor and watchdog

- Watchdog 3 s, three malformed lines in a row restarts, "Reader restarted" is announced once until a valid line arrives, restart backoff 0, 1, 2, then 5 s, at most 256 events per poll. Pass.
- Finding F2 (Info): the bad-line counter resets on any valid line, including a heartbeat. A broken reader alternating two bad lines and one heartbeat never restarts. Not exploitable beyond the reader's own user and the core still rejects each bad line; note for a possible tighter rule (a bad-line rate cap). No action needed.

## Workflows (Tier 2)

rust.yml and fuzz-scheduled.yml:

- Permissions: contents: read at workflow level in both, no job-level raise, no secrets used. Pass.
- Triggers: rust.yml on pull_request only; fuzz-scheduled on schedule and workflow_dispatch. No pull_request_target. Pass.
- Pins: the only action is actions/checkout at the full 40-character hash with a version comment, identical to the hash used in the other workflows. persist-credentials: false everywhere. Pass.
- Event text: no github.event expression in any run step. The concurrency group uses github.workflow and github.ref, which is not in a run script. Pass.
- Caches: none restored. Timeouts: 30, 20, 30 and 90 minutes. Pass.
- cargo-deny is installed with --locked at 0.22.3. Pass. The toolchain comes from rust-toolchain.toml through rustup on the runner: acceptable under section 4.
- Schedule risks (Low): the weekly cron runs only on the default branch, so it exercises merged code only. Fuzz is a debug build with no sanitizer and no uploaded crash input, so a failure shows only as a red run; nobody is notified unless Actions failure emails are on. Advise: have Sonja or Sean check the run weekly or add an issue-creating step in a later change (that needs issues: write, so it would come back to me). Cost: about 50 minutes per week of hosted time, acceptable.
- Pull request fuzz and test steps execute pull request code on a runner with a read-only token and no secrets. Acceptable for this repository; revisit if secrets ever reach these jobs.
- brew install libusb pkgconf is unpinned (advice, not a blocker). Homebrew verifies bottle checksums, so tampering risk is low, but the version floats and a new libusb could change test behaviour or hide a link problem. Acceptable for test and linkage checks; the release build must not take libusb from Homebrew (see gate above). Optionally record the installed version in the job log with brew list --versions libusb so a regression can be traced.

## hardware-test.sh and hardware-test-guide.md

- Read-only: pass. The script only starts the reader and parses its lines. The reader sends only the allow-listed commands. It does not call the device itself.
- F3 (Low, wording): both files say the script "never writes to the Vocaster". The reader does send control transfers that write a command packet (session start and read requests), which section 1 accepts as "reads state and never changes a setting". Change the wording in the script header, its opening message and the guide to "never changes a setting on the Vocaster", so the safety claim is accurate. Same fix as section 1 required for help text.
- Step 10 runs 100 open and close cycles, so 100 session starts while audio plays. This is inside the accepted residual risk (device-side sequence counters only) but Tim should know; the guide already says to listen for dropouts. Step 11 uses kill -9 on the reader: it releases the claim by process exit; safe.
- Reader is started with env -i and an absolute path. Pass. Temporary directories come from mktemp -d and are removed on exit.
- Result file: step numbers, results, reader version and firmware number only, written to docs/evidence/. The dry-run check greps for serial, Bluetooth and address-like text. The firmware identity is a version number, not a serial. I will still scan the result file before commit, as the guide says. Pass.
- The script's sed-based field extraction handles untrusted reader text only for display; no eval or command construction from it. Pass.

## Fix list

1. Sean: add wValue 0 and wIndex 3 with the line references above to docs/protocol-facts.md and update the guide bullet.
2. Sean: change "never writes to the Vocaster" wording (F3).
3. Sean: doc note on Transport::control_out (F1).

## Gates carried to step 4

- Real launcher: absolute in-bundle path, env_clear, no PATH lookup, test.
- Shipped libusb from a pinned tarball with recorded SHA-256, NOTICE entry and replacement route; no Homebrew copy in a distributed build.
- Signing, entitlement (only com.apple.security.device.usb if needed) and section 13 controls.

## Exceptions

None required.

## Final verdict (re-check at commit 4f1d3ac)

Pass. Verified: wValue 0 and wIndex 3 in code and facts page; reworded bad-reply rule; "never changes a setting" wording in script, check script and guide; control_out doc note; 1 second exchange bound (2 x 250 ms plus 5 x 100 ms polls); single invalid_reply fault (deduplicated). All cargo tests pass. Linux line references were taken as stated, not re-read against the kernel source. Facts page re-signed in commit d116afc, 2026-12-23.
