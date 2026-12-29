# Security review: workflow updates 1.17.0

Reviewer: Jed. Date: 2026-12-29. Tier 2 (CI permissions).

## Verdict

Pass. No blocking security issues.

## What was checked

- Token permissions: the workflow default is now read-only. Only `upload` and `upload-swift` have `security-events: write`. Neither runs project code. The two analyse jobs, which do, are read-only. All CodeQL checkouts set `persist-credentials: false`. This is an improvement (OWASP A08, software and data integrity failures).
- SARIF (results file) hand-off: each upload job needs exactly one plain `.sarif` file, holding one CodeQL run with the expected category. The categories match those already on main (read from the code scanning analyses list), so older alerts stay linked.
- Job conditions: a private repository skips all four jobs. `analyze-swift` runs when the `swift` output is true, even if the Rust analysis step later fails. Each upload runs only if its analysis job succeeded.
- `macos/build.sh`: uses `SWIFTC` (lines 17, 31, 42) and `SWIFTFLAGS` (lines 18, 31, 42). It does not set or clear `SDKROOT`, so the compiler receives it from the environment.
- Nothing project-specific lost: the four files are identical to the team templates. The changes are a moved guard step in `ci.yml`, wider web file types, and more general comments and messages. A local run of the guard's file list found no web files.
- `actionlint` on the four files: no output. Semgrep is not installed here; the pull request's semgrep check will cover it.

## Non-blocking notes

1. Low, brief accuracy. `codeql.yml` runs only on pushes to main and on a weekly schedule. The definition of done says pull request checks include the CodeQL upload jobs, but they cannot. Change it to: after merge, confirm `analyze`, `upload`, `analyze-swift` and `upload-swift` succeed on main, and that new analyses appear for both categories.
2. Low, residual risk (OWASP A08). Code run during analysis could still forge a results file with no findings. The file check cannot detect that. This is inherent in the design and is less risk than the old write token. No action.
3. `.claude/workflow-review.md` still marks all four files "not reviewed". The recorded template file ids match the new files. Sonja can record the decisions.

## Not verified

The list of required status checks on main. The command gate blocked the read of branch protection, and I did not try another way. The existing job names `analyze` and `analyze-swift` are unchanged, and no CodeQL job runs on pull requests.
