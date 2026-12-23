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
