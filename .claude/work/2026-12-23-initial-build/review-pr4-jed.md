# Security review of pull request 4 (Rust protocol crate)

Reviewer: Jed. Date: 2026-12-23. Verdict: pass, no blockers.

## Evidence
- cargo test --locked --all-targets: 20 unit tests and 6 property tests pass.
- cargo deny --locked check: advisories, bans, licences, sources ok (one warning: Unicode-3.0 allowance unused).
- scripts/check-rust-rules.sh: pass.
- Checkout hash 3d3c42e5 matches tag v7.0.1.

## Findings by area
- Allow-list: closed enum with three variants and no numeric constructor. Transfer gate allows exactly 3 of 65,536 type and request pairs (tested exhaustively). Section 1 A and B met.
- Reply validation: checks command, error zero, sequence, declared size, and exact length. Reply longer than declared is refused. Amendment C met. The once-per-open limit on session start belongs to the transport crate, not this one.
- Read cap 256 bytes: enforced in read_data, tested. Accepted. Raising it needs review.
- forbid(unsafe_code): in lib.rs and workspace lints. CI grep enforces it.
- Parsing: indexing happens only after length checks, so it cannot panic. Firmware is accepted and reported Tested or Untested, matching section 12. The capability table and fuzz targets (section 12 items 2 and 5) are not yet present; they stay gates before release.
- deny.toml: crates.io only, no git sources, network crates banned, wildcards denied. Good.
- rust.yml: contents read, pull_request only, full hash pin, persist-credentials false, no event text in run, no cache, toolchain from rust-toolchain.toml, cargo-deny installed locked at a pinned version.
- Clean-room: no Linux identifiers or structure found in crates/. Names are the project's own. docs/protocol-facts.md cites Linux file and lines as allowed.

## Non-blocking advice
- The grep covers only scarlett2_. Add SCARLETT2 file-name and struct-name patterns later.
- Weekly cargo audit, SBOM and security.yml path extension remain open from section 11.
- cargo-deny install has no checksum check. Acceptable (crates.io, locked).
