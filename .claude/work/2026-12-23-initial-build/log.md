# Log

2026-12-23 Brief written after intake answers.
- [2026-12-23 14:03:23] subagent completed
- [2026-12-23 14:08:23] subagent completed
- [2026-12-23 14:08:45] subagent completed
- [2026-12-23 14:11:04] subagent completed
- [2026-12-23 14:11:21] subagent completed
- [2026-12-23 14:12:28] subagent completed
- [2026-12-23 14:33:51] subagent completed
- [2026-12-23 14:35:49] subagent completed
- [2026-12-23 14:37:05] subagent completed
- [2026-12-23 14:40:12] subagent completed
- [2026-12-23 14:43:33] subagent completed
- [2026-12-23 14:44:24] subagent completed
- [2026-12-23 14:47:31] subagent completed
- [2026-12-23 15:08:51] subagent completed
- [2026-12-23 15:09:12] subagent completed
- [2026-12-23 15:09:19] subagent completed
- [2026-12-23 15:09:29] subagent completed
- [2026-12-23 15:09:47] subagent completed
- [2026-12-23 15:11:43] subagent completed
- [2026-12-23 15:12:05] subagent completed
- [2026-12-23 15:15:18] subagent completed
PR 3 merged (squash) with Tim approval 2026-12-23. Q26 A: start Rust protocol crate, clean-room from docs/protocol-facts.md, branches from origin/main.
- [2026-12-23 15:39:30] subagent completed
- [2026-12-23 15:41:27] subagent completed
- [2026-12-23 15:41:36] subagent completed
- [2026-12-23 15:47:23] subagent completed
- [2026-12-23 15:48:11] subagent completed
- [2026-12-23 15:48:17] subagent completed
- [2026-12-23 15:48:19] subagent completed
PR 4 merged (squash) with Tim approval. Carol notes to fold into step 2: README version number, mention Rust crate and cargo commands, protocol-facts sentence out of date, padding test. Jed advice: widen Linux-identifier grep; open pre-release gates: capability table, fuzz targets, weekly cargo audit, SBOM.
- [2026-12-23 15:53:00] subagent completed
- [2026-12-23 16:10:12] subagent completed
- [2026-12-23 16:11:09] subagent completed
- [2026-12-23 16:11:12] subagent completed
- [2026-12-23 16:11:18] subagent completed
- [2026-12-23 16:33:59] subagent completed
- [2026-12-23 16:34:18] subagent completed
PR 5 ready for merge approval. Debt for step 3: rust job timeout-minutes; grep errors in check-rust-rules.sh read as PASS; core derives tested flag itself; notice marked seen only after spoken; persist notice at step 4; scheduled long fuzz; release-please version (0.1.0 vs app 0.2) needs Tim decision.
- [2026-12-23 16:34:52] subagent completed
- [2026-12-23 16:37:56] subagent completed
- [2026-12-23 16:43:42] subagent completed
- [2026-12-23 18:10:09] subagent completed
- [2026-12-23 18:11:35] subagent completed
- [2026-12-23 18:11:36] subagent completed
- [2026-12-23 18:12:18] subagent completed
- [2026-12-23 18:20:44] subagent completed
- [2026-12-23 18:21:27] subagent completed
- [2026-12-23 18:21:38] subagent completed
- [2026-12-23 18:26:10] subagent completed
PR 6 reviews passed (head d116afc, CI re-running after Jed signature commit). Step 4 gates: real launcher (absolute in-bundle path, empty environment), pinned libusb tarball with SHA-256, signing and section 13 controls, hardware bit mapping, rusb access check, add Core::on_reader_restarted to the architecture API list, weekly fuzz failures notify nobody.
- [2026-12-23 18:29:44] subagent completed
PR 6 merged (squash) with Tim approval.
- [2026-12-23 19:15:44] subagent completed
- [2026-12-23 19:16:08] subagent completed
- [2026-12-23 19:46:43] subagent completed
- [2026-12-23 19:47:52] subagent completed
- [2026-12-23 19:48:47] subagent completed
- [2026-12-23 19:48:59] subagent completed
- [2026-12-23 20:01:03] subagent completed
- [2026-12-23 20:01:43] subagent completed
- [2026-12-23 20:01:51] subagent completed
- [2026-12-23 20:01:55] subagent completed
PR 7 (step 4a) merged (squash) with Tim approval. 4b debt: untested notice queue stall test, poll-failed Swift test, first output choice must not speak resumed. Follow-up PR: native-app ci-archetype value (Jed reviews). Test copy worktree at /Users/timdixon/Code/Github/AccessVocaster-test is for Tim hardware run; update it to current origin/main when needed.
- [2026-12-23 20:24:41] subagent completed
- [2026-12-23 20:25:20] subagent completed
- [2026-12-23 20:25:28] subagent completed
- [2026-12-23 20:36:37] subagent completed
- [2026-12-23 20:40:30] subagent completed
- [2026-12-23 20:40:56] subagent completed
- [2026-12-23 20:44:00] subagent completed
- [2026-12-23 20:44:48] subagent completed
- [2026-12-23 20:45:41] subagent completed
- [2026-12-23 20:47:33] subagent completed
- [2026-12-23 21:03:14] subagent completed
- [2026-12-23 21:04:01] subagent completed
- [2026-12-23 21:04:18] subagent completed
- [2026-12-23 21:04:41] subagent completed
- [2026-12-23 21:07:49] subagent completed
- [2026-12-23 21:19:18] subagent completed
PR 8 (native-app CI) and PR 9 (step 4b audio) merged (squash) with Tim approval. Dependabot security updates and vulnerability alerts enabled with Tim yes. 4c next: settings, menu, hotkeys, login item, move output UID into core settings and delete UserDefaults key. 4d: pinned libusb, bundle checks, unsigned dmg, count drops in diagnostics, Swift CodeQL on macOS runner. Open for Tim: hardware guide (helper), audio guide, default-output check.
- [2026-12-23 22:13:51] subagent completed
- [2026-12-23 22:14:43] subagent completed
- [2026-12-23 22:14:47] subagent completed
- [2026-12-23 22:14:56] subagent completed
- [2026-12-23 22:15:20] subagent completed
- [2026-12-23 22:15:32] subagent completed
- [2026-12-23 22:16:31] subagent completed
- [2026-12-23 22:17:04] subagent completed
- [2026-12-23 22:46:02] subagent completed
- [2026-12-23 22:46:43] subagent completed
- [2026-12-23 22:46:48] subagent completed
- [2026-12-23 22:46:52] subagent completed
- [2026-12-23 22:47:02] subagent completed
- [2026-12-23 22:48:06] subagent completed
- [2026-12-23 23:03:31] subagent completed
- [2026-12-23 23:03:56] subagent completed
- [2026-12-23 23:03:58] subagent completed
- [2026-12-23 23:07:09] subagent completed
PR 11 (step 4c) merged (squash) with Tim approval. Debt: Swift silenced flag into core; Option-only hotkeys on macOS 15 unverified; count drops in diagnostics; Swift CodeQL; Dependabot PRs 1, 2, 10 need Jed review. Next: step 4d (pinned libusb tarball with SHA-256, bundle checks, unsigned dmg artifact; Jed reviews workflow). Tim hands-on: hardware guide, audio guide, settings guide.
