# Answers

Q1 C. Q2 B (public). Q3 D. Q4 Windows via VM on the Mac. Q5 A. Q6 A (Jacob decides native core vs current stack).

Q7 Follow Tad's recommendation: Apache-2.0, subject to Jed's derivation check. Q8 A. Q9 A. Q10 Target under 100 ms (supersedes 300 ms in requirements.md; speech feasibility to be assessed by Jacob). Q11 UTM with Windows 11.

Q12 A. Q13 A.
Q14 A.
Q15 Allow the repeating muted reminder tone up to 300 ms (Tim). Mute and unmute cues stay under 200 ms.
Q16 A: say "live". Test with real VoiceOver and JAWS voices; revisit if misheard.
Q18 A.
Q19 A.
Q20 A.
Q21 A.
Q22 A.
Q23 A (hotkeys user-set, unset by default).
Q24 A (redacted). Q25 A (Sean fixes CI on feature/initial-import; Jed reviews workflow changes).
Q27 (Tim, unprompted): do not tie the app to a specific firmware version. Replace the hard firmware lock with a documented "tested with" firmware list. Needs Jacob and Jed to amend architecture.md and security-review.md, and Sean to change the Rust crate (step 1 was started with the lock).
Q28 A (structural checks stay; one-time untested-firmware notice naming it; announce only validated controls). New requirement (Tim): ship an installable macOS package so users need not build it. Revisits Q21 (signing).
Q29 C: decide Apple Developer ID signing after the Rust core is finished. Packaging build steps proceed unsigned until then.
PR 5 merged (squash) with Tim approval. Q30 B: first public release version 0.1.0 as the release tool says; align app Info.plist and README to 0.1.0 at step 3.
Q31 A: start step 4 now; Tim runs the hardware guide when he can, results feed a fix pass.
Q32 C: run step 4b (audio) and the CI native-app follow-up as two separate pull requests in parallel.
Q33 A: start step 4c now.
Q34 A: keep built-in system symbols for the menu bar icon.
Q35 C and Q36 A: do 4d and Dependabot PRs as separate branches; sync from template first (merged as PR 12).
Q37 A, Q38 B, Q39 A, Q40 A, Q41 A, Q41a A, Q41b a: merges of PRs 12, 13, 1, 14 approved by Tim.
Q42 A: start Windows research and coexistence gate. Tim decision (2026-12-24): the Mac app is Apple silicon only. No Intel (x86_64) build, no universal build. Drop the x86_64 slice task; README and packaging should say Apple silicon only.
Q43 B: no physical Windows PC now; Tim may borrow one later. Windows waits for the gate test on real hardware (windows-research.md). Product treated as Mac only until then. Jed to read the Focusrite EULA for reverse-engineering terms before any Windows work.
Q44 A, Q45 A, Q46 A, Q47 A, Q48 A, Q53 A: merges of PRs 15, 16, 10, 17 approved by Tim; Swift CodeQL passes on main.
Hardware evidence (Tim, real Vocaster Two, firmware 1769, 2026-12-24): reader release check 7 of 7 pass; reader running keeps Vocaster Hub from taking over; old build failed after about 7 quick start/kill cycles (fault timeout, no retry), recovered only after USB replug; PR 17 (graceful stop, backoff retry) then gave 100 of 100 cycles connected with no audio dropout (Q55 A). Not yet run: audio guide, settings guide, steps 2 to 9 results not recorded here, clean-machine dmg install, VoiceOver checks.
