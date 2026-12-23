# Security governance review before build: AccessVocaster

Reviewer: Jed. Date: 2026-12-23. Tier 2. Not legal advice.
Inputs read: architecture.md, adr-001-portable-core.md, requirements.md, derivation-check.md. I also checked that the template workflows pin actions by full commit hash (they do).

## Verdict

Approved to build, with the amendments and must-do items below. No blocker. Items marked "Gate" must be done before the stated milestone.

## 1. Command classification (Gate: before the reader is written)

Confirmed, with amendments.

- Read-data command (0x00800000): read-only. Confirmed.
- Session-start commands (0 and 2): classified as "initialise session, no setting change". Confirmed on this basis: the two commands are the same ones the Linux driver sends on every probe, they carry no payload that selects a setting, and the prototype ran them on real hardware without changing any state. This is my written classification. Sean must record it in docs/protocol-facts.md with the evidence (source line references, the observed 24-byte read and 84-byte reply) and I will sign that page.
- Amendment A: the allow-list must be a closed enum with exactly three variants and no numeric constructor. A fourth command needs a new review by me.
- Amendment B: the transport must reject any control transfer whose request number or direction is not one of the known read or session pair. Test with a deliberately forbidden command and a forbidden request direction.
- Amendment C: command 2 reply is 84 bytes. Reject any reply longer than the declared buffer and any reply with a nonzero error field. No retry loop that re-sends a session-start command more than once per open.
- Residual risk: a session-start command does change device-side session state (sequence counters). Accepted, because it is how the vendor driver and the prototype behave. Recorded here as the reason the word "read-only" in help must read "reads state and never changes a setting".

## 2. Separate reader helper and its privileges

Confirmed. Amendments:

- The helper runs as the logged-in user. No root, no setuid, no launch daemon, no privileged helper tool, no entitlement beyond what libusb needs for user-space USB. If the hardened runtime is on (it must be, once signed), the only entitlement permitted is com.apple.security.device.usb, and only if testing shows it is needed. The app sandbox is not required for a direct-download app; state this decision in the ADR.
- The helper has no network code. Enforce: `cargo deny` bans network crates in the reader dependency tree (for example reqwest, hyper, tokio net features). Add a test that fails if the reader tree gains any of them.
- The helper writes only to standard output and standard error. It opens no files other than the USB device. Its output type has no string field that can carry identifiers; free text is limited to fixed fault codes.
- The core must treat helper output as untrusted: bounded line length (for example 4 KiB), strict versioned JSON schema, reject unknown fields and versions, drop and restart on three malformed lines in a row. Fuzz the core's reader-line parser as well as the protocol parser.
- Launch the helper by absolute path inside the bundle (from the main bundle path), with an empty environment and no PATH lookup. Never take the path from settings or the environment.
- The IPC is a pipe owned by the parent. No listening socket and no named pipe or file in a shared folder.
- Windows: the same rules. The helper must not require elevation. If a Windows transport needs an administrator-installed driver, that is an exception for Tim to approve in exceptions/ before any build.

## 3. LGPL libusb approach

Confirmed: dynamic linking, in a separate helper, with a replaceable library, meets LGPL-2.1 (or later) obligations, provided:

- Gate: libusb is built from a pinned release tarball whose SHA-256 is recorded in the build script, and the script verifies it. Record the exact version in NOTICE.
- NOTICE carries the LGPL text, the copyright notice and a written offer of, or link to, the exact corresponding libusb source and the build script.
- The user must be able to replace the dylib. Signing does not prevent this for ad-hoc builds. When Tim later signs with a hardened runtime, add the disable-library-validation consideration only if needed, and tell me first, because it weakens protection. Preferred: ship the project's own pinned libusb signed with the same identity, and document the replacement route (re-sign after replacing).
- No static linking and no copying libusb code into project crates. The rusb crate is MIT and links dynamically; use the system-library mode, not the vendored feature that compiles libusb in statically. Check with `otool -L` and a test that the helper has no libusb symbols in its own code.
- The app licence stays Apache-2.0. Apache-2.0 and LGPL-2.1 are compatible for this dynamic-linking arrangement. If Apache-2.0 is paired with a GPL-2.0-only component, that would be a conflict; none is planned.
- Windows: if libusb is used there, the same rules apply, with the DLL shipped beside the helper.

## 4. CI permissions and workflow tokens

Confirmed, with specific rules. The template workflows already use full-commit-hash pins and explicit permissions blocks; new Rust and Mac workflows follow the same pattern.

- Workflow-level `permissions: {}` or `contents: read` as default. Raise per job, never per workflow, and only the named scope needed.
- Pull request workflows run on `pull_request`, never `pull_request_target`, and never check out the head of a fork with write scope.
- Pin every third-party action to a full 40-character commit hash with a version comment. Dependabot (or the template's existing updater) keeps pins current; update by pull request only.
- Prefer `rustup` with `rust-toolchain.toml` pinned to an exact version over a third-party toolchain action. If an action is used for Rust, it must be pinned by hash. Install cargo-deny, cargo-audit and cargo-fuzz with `cargo install --locked` at a pinned version, or from a pinned prebuilt release with a verified checksum.
- `actions/checkout` with `persist-credentials: false` everywhere except a job that must push (none are planned).
- Never interpolate `${{ github.event.* }}` text (branch names, titles, bodies) directly into `run:` scripts. Pass through `env:` and quote.
- Caches (cargo registry, target) must not be restored on release builds. Release builds use a clean tree, `--locked` and `--frozen`.
- Release workflow: manual `workflow_dispatch` only. Permissions: contents write for draft release creation only. Creates a draft, never publishes. Environment protection with required reviewer (Tim) before the signing job runs. Produces SHA-256 checksums and a build provenance attestation (`actions/attest-build-provenance`, pinned) if available.
- Signing secrets (see section 8) exist only in a protected environment, never in repository-level secrets, and are unavailable to pull request workflows.
- Self-hosted runners: none. Hosted runners only, so there is no persistent state and no hardware access. Hardware tests are manual, recorded in docs/evidence/.
- Windows CI job: same permissions, core and protocol only.
- Any change to .github/workflows/ is Tier 2 and comes to me.

## 5. Supply chain and Rust dependency rules

- Cargo.lock committed. CI uses `--locked`.
- `cargo deny` gates: advisories (deny on vulnerabilities, deny on unmaintained and yanked crates unless excepted in deny.toml with a reason and expiry), licences as in architecture section 9, bans (no duplicate-version sprawl beyond a reviewed list, no network crates in the reader tree), and sources (crates.io only; no git dependencies, no alternative registries).
- Also run `cargo audit` on a schedule (weekly) so a new advisory against a merged lockfile raises an issue.
- Dependency budget: the protocol and core crates should have near-zero third-party dependencies (serde and serde_json, a bit-handling helper if needed). Each new crate in the reader or protocol tree needs a one-line justification in the pull request, a check of maintainer history, download count, licence, and `unsafe` use (use `cargo geiger` or equivalent output).
- `#![forbid(unsafe_code)]` in vocaster-protocol, accessvocaster-core and vocaster-reader. Unsafe is allowed only in accessvocaster-ffi (needed for the C boundary) and each block carries a safety comment and a test. A CI grep enforces the forbid lines.
- No build scripts (`build.rs`) or procedural macros from new crates without my review, since they run arbitrary code at build time. Existing known ones (rusb's libusb link step, serde derive) are accepted.
- Swift: Swift Package Manager dependencies are avoided. If one is needed, pin by exact revision hash and review as above.
- Third-party code and downloaded tools in scripts: verify checksums, never `curl | sh`.
- Run Semgrep (Rust and Swift rulesets) and Trivy filesystem scan in CI via the template's security.yml, and extend its paths to cover crates/ and apps/.
- Generate an SBOM (for example cargo-cyclonedx) for each release and attach it to the draft release.

## 6. Clean-room rule for the Rust protocol crate

Confirmed and tightened. The derivation-check verdict stands for the prototype C; the Rust crate is a new expression, which strengthens the position, provided the rule is followed.

- Sean writes docs/protocol-facts.md first. It lists each fact (number, layout, order, rule), its source (Linux read, observation, or both), and the date. No Linux code or comments pasted into it.
- The Rust crate is written from the facts page and from live device observation only, with the Linux file closed. Do not port the Linux register or config tables, names (scarlett2_*, SCARLETT2_*), comments or struct layout. The `RegisterId` names and the capability table are the project's own wording.
- The pull request description for the protocol crate states "written from docs/protocol-facts.md; no Linux source consulted during writing" and I check that it is true by a diff scan for known Linux identifiers (a grep list in scripts/, run in CI).
- Credits: NOTICE credits the Linux driver authors as a courtesy and the README links to it as a cross-check source, as set out in derivation-check.md.
- The vendor register map (register-map.tsv) and the diagnostics stay out of the repository. The capability table holds only offsets, types and ranges that were confirmed on hardware.
- If anyone later needs a larger table from the Linux file, stop and ask me; a second pair of eyes writes it from the facts, not the first.

## 7. OWASP Top 10 (2021 names) mapping

- A01 Broken access control: the helper runs unprivileged; command allow-list as a closed enum; settings file and cache owned by the user with mode 0600 and 0700. No remote interface.
- A02 Cryptographic failures: no secrets stored by the app; no network. Release checksums and signing only (section 8).
- A03 Injection: no shell, no `say` command with unescaped text. The `say` fallback is called with an argument array, never through a shell, and text is passed on standard input or after `--`. Settings JSON parsed with schema validation. C interface strings are length-bounded and UTF-8 validated.
- A04 Insecure design: fail closed (R-0.3), unknown never equals unmuted (R-0.4), safe output never falls back to default, the reader cannot write by construction.
- A05 Security misconfiguration: hardened runtime when signed, minimal entitlements, no debug or `sim` code in release (bundle check), no Homebrew paths, least-privilege CI.
- A06 Vulnerable and outdated components: cargo deny, cargo audit, Trivy, pinned libusb with a recorded version and a scheduled review, Dependabot for actions.
- A07 Identification and authentication failures: not applicable (no accounts). Release approval uses Tim's protected environment.
- A08 Software and data integrity failures: pinned actions, locked dependencies, libusb checksum, release checksums and attestation, no auto-update, no downloaded code at run time. Parser of untrusted device bytes is fuzzed.
- A09 Security logging and monitoring failures: logs hold event types and timestamps only, are size bounded and rotate, and contain no identifiers or output device names (D1). No remote logging. Fault codes are enough to diagnose.
- A10 Server-side request forgery: not applicable, no network. Enforced by the no-network rule (R-0.2) and a test that the app and helper link no networking frameworks. For the Mac app, no network entitlement is requested.

Added local risks: malformed device bytes (fuzz, bounded parsing, `forbid(unsafe)`), local denial of service by a stalled USB call (one-second timeout, watchdog, kill), file path attacks on the cache (fixed directory, no user-supplied paths in cache keys: key is a hash).

## 8. UK GDPR

Confirmed: no personal data is processed by design. Controller position: the user's own machine, no transfer to the project. Therefore no lawful-basis record, no retention schedule beyond the cache and log bounds, and no data subject request route are needed beyond the privacy notice.

Must hold:

- No device serial number, Bluetooth address, device name or audio: excluded by type in the snapshot (confirmed approach).
- Vendor and product IDs are model identifiers, not personal data.
- Output device UID and name: stored as a UID in local settings only (preferences). Never logged, never in evidence files, never in issue reports. A user-chosen output named after a person is the risk. Log "output present or lost", not the name.
- Evidence files in docs/evidence/ are scripted to exclude identifiers; I scan them before each commit.
- Speech cache holds only synthesised phrase buffers of the app's own fixed phrases, in the user caches folder, bounded in size, deletable from settings ("Clear voice cache").
- Privacy notice in README must say: no data leaves the device, what is stored locally, how to delete it (settings file path, cache folder).
- If crash reports, analytics or update checks are ever added, that is a new Tier 2 item with a Data Protection review first (matches D1).
- GitHub issue templates should warn users not to paste logs with device names or serial numbers.

## 9. Signing and notarisation without secrets in the repo

- Until Tim approves: ad-hoc signing only (`codesign -s -`), documented in README. No credentials needed.
- When Tim supplies an Apple Developer ID: certificate and notarisation credentials live only in a protected GitHub environment (required reviewer: Tim) as encrypted secrets. Prefer an App Store Connect API key for notarytool over an Apple ID and app-specific password. Import the certificate into a temporary keychain created and deleted within the job, with a random keychain password generated per run.
- Signing job runs only from `workflow_dispatch` on the main branch, never on pull requests, never from forks, never with cache restore.
- Never echo secrets; no `set -x` in signing scripts; mask any derived value; do not upload the keychain, `.p12` or `.p8` as artefacts.
- Repository check: secret scan (gitleaks or Trivy secret scanning, already in template) plus `.gitignore` entries for `*.p12`, `*.p8`, `*.cer`, `*.provisionprofile`, `*.mobileprovision`. Add them now.
- Bundle identifier is neutral (tied to the project name), decided by Tim, and set before any signing. Changing it later breaks login item and settings.
- Staple the notarisation ticket and publish SHA-256 checksums. Verify with `codesign --verify --deep --strict` and `spctl --assess` in the release workflow.
- Windows signing (if ever): same pattern, certificate in the protected environment, preferably a cloud signing service so no private key is stored in GitHub. Not needed until a Windows build exists.
- Any signing or notarisation step is an exception-free path only once Tim approves; record approval and date in the work log. Until then, no `exceptions/` entry is needed because nothing is bypassed.

## 10. Hotkey and login-item risks

Hotkeys:

- Use the Carbon `RegisterEventHotKey` mechanism (or `MASShortcut`-style equivalent written in-house) for global hotkeys, not a keyboard event tap. A tap requires Input Monitoring permission and can read every keystroke; do not request it. State this in help.
- Global hotkeys are registered only for user-visible actions (status on demand, mute announcement repeat). Defaults must not clash with VoiceOver or JAWS commands; make them user-changeable and unset by default, or use a combination with at least two modifiers that Carol confirms against VoiceOver and Windows screen reader keys.
- No hotkey ever changes a device setting (app is read-only), so a spoofed or stray key press has no effect beyond speech.
- On Windows, `RegisterHotKey` only; no low-level keyboard hook.
- No Accessibility (AXIsProcessTrusted) permission and no Screen Recording permission. If a feature seems to need them, stop and ask me.

Login item:

- Off by default. Use `SMAppService.mainApp` (macOS 13 and later), registered only on the user's explicit toggle, and unregistered on toggle off and on uninstall instructions. No launch agent plist files written by the app, no launch daemon, no privileged helper.
- The login item must launch the same signed bundle path. Document that moving the app invalidates it.
- Windows: a per-user Run registry key (HKCU), or the Startup folder shortcut, added only on toggle, removed on uninstall. Never HKLM and never a service or scheduled task with elevated rights.
- Login item state is shown in text and read back from the system (do not trust a stored flag).
- Reminder timer risk: an announcement tone loop could be heard in a call if output falls back. Already covered by the no-default-fallback rule. Add a test that the reminder stops on output loss and sleep.

## 11. Must-do list for Sean

Before the first Rust commit:

1. Add `.gitignore` entries: inputs/, diagnostics/, build output, speech caches, `*.aiff`, `*.p12`, `*.p8`, `*.cer`, provisioning profiles, `.env`. Confirm nothing from inputs/ is tracked.
2. Write docs/protocol-facts.md (facts, source, date), including the session-start classification and evidence for me to sign.
3. Create deny.toml (advisories, licences, bans incl. network crates in reader tree, sources crates.io only), rust-toolchain.toml with an exact version, and commit Cargo.lock.
4. Add `#![forbid(unsafe_code)]` to protocol, core and reader; add a CI grep to enforce it.
5. Replace the "derived from" header per derivation-check.md; add NOTICE with Linux authors credit and libusb LGPL text; add LICENSE (Apache-2.0).
6. Add the Linux-identifier grep (scarlett2_ and SCARLETT2_) to CI, failing on a match in crates/.

During the build:

7. Command enum with three variants, no numeric constructor, with tests for forbidden command and forbidden direction (Amendments A to C).
8. Reader runs unprivileged; launched by absolute in-bundle path with an empty environment; line length and schema limits on its output; fuzz both parsers.
9. Neither the app nor the helper links a networking library or requests a network entitlement; add a test.
10. The `say` fallback and any process spawn use argument arrays, no shell, no untrusted text in the command line.
11. Logs bounded, no identifiers, no output device names; a test that a log with a fake device name in the settings stays free of it.
12. Settings and cache files created mode 0600 and 0700; "Clear voice cache" action.
13. libusb build script: pinned version, SHA-256 verification, install name rewrite, version recorded in NOTICE. Use the system-library mode of rusb, never the vendored static build.
14. Linkage check (otool, Homebrew path search) and a check that the release bundle has no sim code, as in architecture sections 7 and 8.
15. Workflows: default `permissions: contents read`, hash-pinned actions, `persist-credentials: false`, no `pull_request_target`, no untrusted text in `run:`, release is a manual draft behind Tim's environment approval, scheduled `cargo audit`, SBOM and checksums in the release.
16. Hotkeys via Carbon RegisterEventHotKey only; no event tap; login item via SMAppService only, off by default, state read from the system.
17. Extend template security.yml scan paths to crates/, apps/, packaging/ and fixtures/.
18. Fix the hard-coded Homebrew path (goes away with Python removal); change the bundle identifier once Tim decides.

Before release (Gate):

19. Recorded audio-coexistence test and 100-cycle test evidence in docs/evidence/, scanned by me for identifiers.
20. Privacy notice and "reads state, never changes a setting" wording in README and help.
21. Windows: no build until the coexistence gate evidence is reviewed by me; any driver install or elevation needs Tim's recorded approval.

## Exceptions

None required at this stage. Ad-hoc signing is a stage, not a bypass.

## Questions for Tim (unnumbered, for Sonja to number)

- Do you want to supply an Apple Developer ID for signing and notarisation now or later? Recommended: later, after the first tested build; ad-hoc until then.
- Is the app being direct download only (no Mac App Store)? Recommended: yes, since the App Store sandbox would likely block USB vendor access and complicate LGPL replacement.
- Do you approve the global hotkeys being user-set and unset by default? Recommended: yes, avoiding clashes with VoiceOver.
