# Test report: pull request 4, Rust protocol crate (Carol)

Commit tested: 1273fea, in a temporary worktree (removed afterwards).

## Verdict: pass, with minor notes

## Results

- Python unit tests: 7 run, 7 passed.
- cargo test: 20 unit tests and 6 property tests passed. Doc-tests: none.
- cargo fmt --check: clean.
- cargo clippy --all-targets with warnings denied: clean.
- No web UI in this stage; no visual pass.

## Test quality

- Tested firmware (1769): covered, reports Tested.
- Untested firmware (1770 and 0): covered, reports Untested and still accepted.
- Wrong device: covered for wrong product and wrong vendor. Note: wrong product and wrong vendor are each tested with firmware 1769 only; adequate.
- Malformed, short, empty, truncated and overlong replies: covered by unit tests plus property tests (any length other than declared is refused, header-byte corruption, arbitrary bytes never panic).
- Sequence handling: covered, including the rule that sent sequence 1 may return 0 only.
- Wrong command, non-zero error, read-length bounds, 84-byte session reply: covered.
- Closed allow-list: covered. Exactly three distinct command values, wire values match the facts page, wrong direction or request refused, and an exhaustive check that only three transfers pass.
- Gap (low): no test that a reply with non-zero padding is refused. The facts page says padding is zero. Confirm intent.

## Documents

- No em dashes or en dashes in README.md or docs/protocol-facts.md. Headings are in order with one H1. Plain language.
- Firmware wording matches Tim's direction: tested with 1769, any firmware accepted, reported as untested.
- README claims "Tested by the author" and the physical-change confirmations. I cannot verify these; they rest on the author's observations and the capability table says which are unconfirmed. Acceptable.

Notes:

1. README says "version 0.2" but the VERSION file reads 1.16.4. Inconsistent; check which is correct.
2. README does not mention the new Rust crate or how to run cargo test, fmt and clippy. Add to Build and test.
3. docs/protocol-facts.md says "Future code is written from this page", but the crate now exists. Reword to present tense.
4. Tables carry much of the content; they are readable by VoiceOver but long. Acceptable.
5. README says the app needs building; Tim has asked for a packaged install. Not in scope for this PR.

## Handoff

No blocking issues. Not committed, not merged.
