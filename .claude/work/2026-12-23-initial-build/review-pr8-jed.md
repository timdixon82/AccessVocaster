# Review of pull request 8: native-app CI archetype (Jed)

Verdict: rework (one small blocking fix, the web-files guard is too narrow).

## Checks against the plan

- Exact match: pass. All four workflows compare with `[ "$value" = "native-app" ]`. Codeql uses elif on the same exact test.
- No Python steps: pass. Python steps remain keyed to python-tool only.
- Web skips do not weaken other archetypes: pass. native-app is only added to the skip conditions. No condition for another archetype changed.
- Permissions: pass. ci, lint and accessibility keep contents read. codeql has actions read, contents read, security-events write, which CodeQL needs.
- Pins: pass. No new actions added. Existing ones are pinned by full hash.
- Event text in run steps: pass. No github.event, head_ref or actor values appear in any run step. The only github.event use is the codeql job-level if.

## Blocking issue: guard bypass

Files: the guard step, identical in ci.yml, lint.yml and accessibility.yml.

The pathspec is only `*.html`, `*.css`, `*.js`. Git pathspecs are case-sensitive and do not cover other web types. A tracked page.HTML, .htm, .xhtml, .mjs, .cjs, .jsx, .ts, .tsx or .svg (SVG can carry script) passes the guard, and the web checks are skipped. Renaming a web file to any of these defeats the guard.

Fix: add these pathspecs with case-insensitive matching, for example `':(icase,glob)**/*.html'` and the same for htm, xhtml, css, js, mjs, cjs, jsx, ts, tsx, svg. Keep the exclusions for fuzz, target and .claude. Note macos/Tests/main.swift and macos/Sources are Swift, so they do not trip the guard. Currently no web files are tracked, so the guard passes today.

## Decisions

- CodeQL language rust for native-app: yes. Rust is a supported CodeQL language, and the repository has Rust crates (core and ffi). Use the default build mode.
- Swift: do not add to this pull request. Swift analysis needs a macOS runner and a build, which does not fit this ubuntu job. Raise a separate Tier 2 follow-up pull request adding a macOS Swift job or matrix entry (the macos folder holds the Swift sources).
- Repository is public (confirmed), so the codeql job-level private check lets it run. Existing CodeQL analyses on main are present.
- Security settings: not disabled by this pull request. Secret scanning and push protection are enabled. Default setup for code scanning is not-configured, so the workflow is the active setup. Dependabot security updates show disabled: this predates the pull request and is not changed by it, so flag it to Tim as a separate question.

## Follow-up tasks

- Widen the guard pathspec as above, in all three workflows.
- Add Swift CodeQL on macOS in a follow-up.
- Record native-app in the template sync allow list so the sync does not overwrite it.

## Re-check of commit b77e5ca (Jed)

Verdict: pass.

The guard in ci.yml, lint.yml and accessibility.yml is now identical in all three files and uses icase pathspecs for html, htm, xhtml, css, js, mjs, cjs, jsx, ts, tsx and svg.
Index-only test with A.HTML, B.MJS, C.TsX, D.SVG, e.htm, f.xhtml, g.jsx, h.cjs, i.CSS, j.Js, k.TS: all listed.
Exclusions held: fuzz/z.html, target/z.js and .claude/z.svg were not listed; ok.swift and README.md were not listed.
Index reset, nothing committed. Diff from 4809644 to b77e5ca touches only those three workflow files (4 lines).
