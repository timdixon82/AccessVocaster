# Brief: AccessVocaster initial build

Status: active
Tier: 2 (greenfield; USB hardware access, public release, third-party provenance)
Mockup mode: D (none)

## Goal

Accessible Mac and Windows companion apps for the Focusrite Vocaster Two. They announce physical control changes (mute, gain, microphone selection, Enhance, Auto Gain) by speech and tones, without Vocaster Hub open. Continue the prototype in the zip VocasterFeedback-0.2-source.zip (extracted copy in session scratchpad); do not rebuild from scratch. Read its HANDOVER.md, README.md and DESIGN.md first.

## Decisions (Tim, 2026-12-23)

- Licence: decide after Tad's provenance review (Q1 C).
- Repository: public from the start (Q2 B). Do not commit the vendor register map or diagnostics until the review clears redistribution.
- Delivery: harden and package Mac first, then Windows (Q5 A).
- Windows testing: Windows VM on the Mac, USB passthrough (Q4).
- Architecture: native core versus current Swift, Python and C stack is open (Q6, unanswered).

## Out of scope

- Any write to device settings (device reader stays read-only).
- Replacing or detaching the Focusrite audio driver; using Zadig.
- Developer-account signing or notarisation without Tim's credentials and approval.
- Claiming support for other devices or untested platforms.
- Recording or sending audio anywhere.

## Risk and rollback

Risks: interfering with microphone operation, USB claim conflicts with Hub, licence contamination, VM passthrough not matching real Windows driver behaviour. Rollback: work on branches, nothing merges without Tim; no installer released until Carol's checklist passes.

## Definition of done (first build)

Mac app relocatable, no Homebrew dependency, tested on a clean Mac; reconnect and output-loss handling robust; automated tests and CI; accessible README and help; provenance and licence recorded; Windows approach validated and documented, Windows build delivered only if coexistence with the driver is confirmed.

## Chain

Tad requirements and provenance, Simon design, Jacob architecture, Jed security governance, Sean build, Jed and Carol test, merge gate.
