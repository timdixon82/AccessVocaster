# ADR 001: Portable Rust core with native front ends

Status: proposed. Date: 2026-12-23. Author: Jacob. Tier 2. Full design: `architecture.md`.

## Context

The prototype is Swift for the Mac interface, a Python bridge and state model, and C with libusb for USB. It depends on Homebrew Python and libusb, so it is not relocatable. The product must also run on Windows, where the Python and C transport do not apply as they are. Tim gave the choice of stack to Jacob (Q6). New constraints: announcement within 100 ms (Q10), public repository with Apache-2.0 expected (Q7), Windows tested in a UTM virtual machine (Q11).

## Decision

1. Write the shared logic in Rust as a workspace: protocol, transport trait, reader helper, core, and a C interface.
2. Run USB access in a separate reader helper process that the core supervises, kills and restarts.
3. Use native front ends: Swift with AppKit on Mac now; the Windows front end is chosen when Windows work starts, after the coexistence gate.
4. On Mac, the first transport is libusb as a dynamic library inside the bundle, used only by the helper. A native IOKit transport is a later option.
5. No Windows transport is chosen. A research gate decides it. If coexistence with the Focusrite driver cannot be shown, no Windows build ships.
6. Speech is pre-rendered per user on their own machine into memory buffers for the closed phrase set and played on an always-running engine bound to the chosen output. Live synthesis is used only for text that is not time-critical.
7. Reading is driven by device notifications, with a 25 ms poll as fallback per register group.
8. Reader access is limited by type: reads go through a `RegisterId` enum and a three-command allow-list, and the snapshot type has no field for personal identifiers.
9. No firmware lock (Q27, Q28). The app keeps a "tested with" firmware list. Untested firmware gets a one-time notice naming it, all structural reply checks stay on, and only validated controls are announced.
10. Ship an installable macOS package so users need not build (Tim, revisits Q21): relocatable bundle with the Rust helper and a pinned, checksummed, bundled libusb dylib (LGPL); no Python or Homebrew; universal build or labelled arm64 and x86_64 packages; a .dmg (or .pkg); no Apple-generated speech shipped, cache built per user at first run. Releases are manual drafts behind Tim's protected environment. Frictionless install needs Developer ID signing and notarisation, which needs Tim's Apple Developer membership. Options and order of work are in `architecture.md` section 8. Packaging is blocked until the Python bridge is replaced.

## Alternatives considered

- Keep Swift, Python and C. Rejected: bundling Python is heavy and fragile, and Windows would need a second implementation.
- Swift on Mac and C# on Windows, with the logic written twice. Rejected: the two copies drift and every fix is made twice.
- C core. Rejected: weaker safety for parsing bytes from a device, and weaker test and fuzz tooling.
- Cross-platform UI toolkit (Qt, Electron, wxPython, Tauri). Rejected: native menu bar, tray and focus accessibility is not reliable enough for the primary user.
- Reader inside the app process. Rejected: a hung USB call cannot be killed, so a claim could leak. A helper process can be killed and the system frees the claim.
- Ship pre-rendered speech. Rejected on provenance grounds (Apple voice terms).
- Poll every 60 ms as in the prototype. Rejected: it adds up to 60 ms before the 100 ms target is even considered.

## Consequences

Good:

- Removes Python and Homebrew, so the bundle can be relocatable.
- One tested implementation of protocol, state and policy for both platforms.
- A clean protocol implementation supports the Apache-2.0 position.
- Crash isolation and clean claim release for the reader.
- Cue and cached speech can meet 100 ms on wired and built-in outputs.

Costs:

- More languages and a C boundary to maintain, and a Rust toolchain in CI.
- A rewrite of the prototype logic, guarded by porting the seven existing tests and by hardware evidence.
- Bluetooth outputs and live speech cannot meet 100 ms, and gain is measured after its settle window. Help states this.
- libusb stays as an LGPL dependency on Mac. Notice and source offer go in `NOTICE`.
- The Windows outcome is open, and the UTM test is weaker evidence than a physical PC. If the Windows driver does not run on an ARM guest, the VM approach changes.

- Untested firmware is allowed, so a changed reply format is caught only by structural checks, not by a version gate. The tested list and the hardware matrix must be kept current.
- Unsigned distribution is poor for screen reader users; the cost of an Apple Developer membership is Tim's decision.

## Follow-up

- Jed: confirm the session-start command classification, the LGPL approach, and CI permissions.
- Sean: write `docs/protocol-facts.md`, then build in the order in `architecture.md` section 11.
- Windows front end language gets its own ADR after the gate.
