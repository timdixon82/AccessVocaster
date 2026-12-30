# Test report: pull request 3 (feature/initial-import), Carol

Verdict: rework (one gate gap, two minor notes). Tested in a temporary worktree, now removed. No web UI and no installer at this stage.

## Unit tests

`python3 -m unittest discover -s tests -v` ran 7 tests, all OK.

## Documents read for screen-reader friendliness

README.md and docs/protocol-facts.md:

- Heading order: one H1, then H2 and H3 only, none skipped. Pass.
- Em dashes: none found by search. Pass.
- Link text: descriptive in all links. Pass.
- Plain language and honest limits: the README has a clear "Honest limits" section (no VoiceOver or JAWS test yet, ad-hoc signed, not notarised). Pass.
- Minor: protocol-facts.md uses unexpanded terms (little-endian, bcdDevice, USB). Acceptable for a technical page, but the README links to it, so add a one-line note that it is technical.
- Minor: README says only Host mute is confirmed by a real button press. protocol-facts.md says gain and Enhance are confirmed by a physical change. These are consistent only if "button press" is read narrowly. Suggest rewording to "confirmed by a physical change".

## Apple speech check: FAIL as a release gate gap

- macos/build.sh runs create_speech.py (uses /usr/bin/say) and copies the .aiff files into the app bundle Resources. The default build therefore embeds Apple-voice audio inside the .app.
- provenance.md (section 5) and requirements.md line 125 say Apple voice audio must never ship; architecture.md says render on the user's own Mac at run time.
- For a local build for the author's own use this is acceptable. If the .app is ever distributed, it breaks that rule. Nothing in README.md, docs/release-process.md or the build script flags this as a release gate. README says the build "generates cached speech on your machine", which is true but hides that the files end up inside the bundle.
- Required: add an explicit release gate (docs/release-process.md and a README note) that distributed builds must not contain speech/*.aiff, or add a build flag that omits it. Sean to action via Sonja.

## Supported-hardware matrix

- Vocaster Two firmware 1769 on macOS "Tested by the author": matches Observed sources. Pass.
- Other firmware "Refused on purpose": matches the documented firmware refusal. Pass.
- Vocaster One, Windows, Linux: stated as unsupported or unavailable, no unverified claim. Pass.
- Caveat: "Tested" is by one author on one Mac. README says this elsewhere, so no change needed.

## Recommendations

No specialist dispatch needed at this stage (no UI). VoiceOver and JAWS evidence remains outstanding and is stated honestly in the README.

## Re-test verdict (commit 15b370b)

Pass. Blocking item fixed: build.sh makes no speech files by default, the --with-local-speech flag exists, README has a Release gates section, README and protocol-facts agree on confirmed controls, headings in order, no em dashes. Unit tests: 7 pass. All PR 3 checks pass.
