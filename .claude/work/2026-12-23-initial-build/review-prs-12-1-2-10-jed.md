# Security review: pull requests 12, 1, 2 and 10

Reviewer: Jed. Date: 2026-12-24. Tier 2.

## PR 12, template sync 1.16.4 to 1.16.7: REWORK

Blocking finding 1 (project setting regressed, OWASP A04 and A09, false-green scan):
.github/workflows/codeql.yml removes the branch that maps ci-archetype native-app to CodeQL language rust. That branch was added by PR 8 (project customisation). After this PR merges, the archetype step falls through to javascript for native-app, so CodeQL initialises with javascript on a Rust repository. The repo has no JavaScript worth scanning, so the scan is a false green. Fix: restore the elif for native-app giving rust in this PR (and record the customisation as a backport candidate with scripts/record-backport.sh so the next sync does not undo it again). .github/ci-archetype on main still holds native-app, so that file is intact.

Blocking finding 2 (merge conflict with PR 1): PR 12 pins html-validate 11.28.0 in ci-tools/lint-tools. PR 1 moves it to 11.29.0. Whichever merges second conflicts, and merging PR 12 first would leave the older version.

Checks that passed:
- codeql-action v4.39.6 pin 819595899d1cfe1cc8699600736abce75d59edb3 matches the upstream tag (annotated tag dereferenced).
- release-please-action v5.0.2 pin 668c1de704f17c706ec89857d41bc761a4835d9a matches the upstream tag.
- Workflow permissions in codeql.yml are unchanged (actions read, contents read, security-events write). release.yml change is the one-line hash bump only.
- settings.json: only additions. Four new deny rules for the plugin and claude.ai GitHub connector delete tools, and a wider hook matcher so merge tools on any GitHub-named connector go through the hook. No allow rule added, nothing removed.
- Hooks: command_gate.py adds detection of merges through gh api (REST merge paths, GraphQL merge mutations, method override, variable endpoints), asks rather than allows, and fails closed on unreadable quoting. pre-tool-use.sh adds is_mcp_merge, which always asks, and normalises connector names so the deny-list applies. The hard deny-list and redaction path are unchanged (redact.sh only gains the executable bit). Gate is strengthened, not weakened. Residual risk, already documented in the code: a push or merge hidden in a script, alias or variable is not seen, and this repo has no ruleset on main.
- scripts/record-backport.sh: priority allow-list, source field rejects shell metacharacters, values written with printf data arguments. Low note: description and note are not checked for newlines, so a value could forge extra list lines in the candidates file. Not exploitable beyond file content.
- ci-tools: semver 7.8.5 to 7.8.6 and html-validate 11.27.0 to 11.28.0, lock file integrity values consistent with registry.npmjs.org resolved URLs.
- CLAUDE.md: one new shell rule and project map lines. No secrets.

CI: all 13 checks pending at review time. Must be green after the fix.

Safe to merge now: NO. Safe after fix: yes, once codeql.yml keeps the rust mapping and CI is green.

## PR 1, html-validate 11.27.0 to 11.29.0: PASS WITH CONDITIONS

Change is limited to ci-tools/lint-tools package.json and lock file; dev-only linter. Checks: Pa11y and build failed, others passed. The Pa11y failure is a Chromium launch failure (Failed to launch the browser process), an environment problem not related to html-validate. The branch is old and predates the native-app archetype, so build and Pa11y may fail on stale base. Rebase with a Dependabot rebase comment and re-run. Conflicts with PR 12 (see above): decide the version once, preferably merge PR 1 after PR 12 is fixed and rebased.
Safe to merge: not yet. Needs a rebase and green CI. Risk of the bump itself is low.

## PR 2, github-actions group of four: PASS WITH CONDITIONS

Hashes verified against upstream tags:
- codeql-action v4.39.7: 536ab0cf61cdc964bbc218ac93b5274e7c297b2c matches (annotated tag dereferenced).
- upload-pages-artifact v5.0.1: 184611a949513b20f61dfa428290541c8711cfdf matches.
- release-please-action v5.0.3: 551209b7dd10cb61b2fbcdce28aa097d1e689759 matches.
No permissions blocks changed. Diff shows three distinct actions; the fourth update in the group is not in the diff beyond the repeated codeql init and analyze lines (init and analyze count as two). Flags: PR 2 pins codeql v4.39.7 and release-please v5.0.3, while PR 12 pins v4.39.6 and v5.0.2. Both touch the same lines, so they will conflict; merge PR 12 (fixed) first, then rebase PR 2 and it will then supply the newer pins. CI: Pa11y and build failed, same Chromium launch failure and stale base as PR 1; rest green.
Safe to merge: not yet. Needs a rebase after PR 12 and green CI.

## PR 10, axios 1.20.0 to 1.23.0: PASS WITH CONDITIONS

Dev-only transitive dependency in ci-tools/accessibility-tools lock file. Requires follow-redirects ^1.16.2 (raised) and drops proxy-from-env, which reduces the dependency surface. Integrity hash present, resolved from registry.npmjs.org. No install scripts added. CI: only the rust job failed, in vocaster-reader launcher test a_reader_whose_output_pipe_is_closed_exits_by_itself (exit 0 versus expected 1). That test is unrelated to a ci-tools lock file and looks like a timing flake or a pre-existing issue on Linux. No recent main runs of ci.yml were found to compare. Recommend re-running the job; if it fails again, Sean investigates the test separately.
Safe to merge: yes in security terms; wait for a green re-run of the rust job.

## PR 14

Dependabot github-actions group, 5 pins across 4 actions. PASS, safe to merge.

Hash check (tag resolved upstream, annotated tags dereferenced):
- shivammathur/setup-php 2.41.0 (tag has no v prefix): c91f2a26... matches.
- github/codeql-action v4.39.7: annotated tag dereferenced to 536ab0cf..., matches init and analyze.
- actions/upload-pages-artifact v5.0.1: 184611a9... matches.
- googleapis/release-please-action v5.0.3: 551209b7... matches.

Release notes:
- codeql-action 4.39.7 fixes GHSA-r4rr-x8p7-qv2x (token exposure from init) and bumps the CodeQL bundle to 2.27.7. Security-positive. No tools input is set here.
- setup-php 2.41.0 changes the update default to true and moves Ubuntu to the Sury repository. The step only runs if composer.json exists, and none does, so no effect today. Low risk.
- upload-pages-artifact 5.0.1 and release-please 5.0.3 are test, dependency and dist rebuild changes only.

Diff scope: one line per pin in ci.yml, codeql.yml, deploy.yml, release.yml. Permissions, triggers, secrets and run steps are unchanged. No new event text in run steps.
The diff does not touch actions/checkout, upload-artifact or the packaging workflow.
CodeQL: the native-app to rust mapping is intact on the PR branch codeql.yml (checked via the contents API). The local working copy is stale and lacks it, so main must be updated after merge.
CI: all 13 checks pass, including semgrep, trivy, gitleaks, dependency-review and rust.
