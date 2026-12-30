# Test report: PR 20 About window author and project link

Head 6ee61c1, branch about-author-repo. Tier 1 combined review. Verdict: pass (static review).

## Checks

- Wording: three added sentences read cleanly aloud. The line "The app itself never connects to the network. The button only asks your browser to open the page when you choose it." is true: the button calls NSWorkspace.shared.open on a constant URL.
- URL: exactly https://github.com/timdixon82/AccessVocaster, in code, README and test.
- Personal data: only "Tim Dixon", which Tim asked for. No email, machine name or domain in the diff or in InfoWindows.swift.
- Networking: no networking framework added, so packaging/macos/check-bundle.sh is unaffected.
- Focus and keys: window.initialFirstResponder is the heading (line 115). Tab order is heading, "Open project page on GitHub", "Close". Escape is bound to Close (line 96). The title-bar close control remains (styleMask closable).
- README: adds an About section only. The Licence section naming Apache License 2.0 is unchanged.
- Test: Step4cTests covers author, display text, exact URL, button order and heading focus, plus the no-em-dash check over the new text.

## Not done

Swift tests and a live VoiceOver pass were not run here. The Mac app CI job runs the Swift tests.

## CI

Passed: lint, build, gitleaks, dependency-review, Pa11y and axe, Playwright. Pending when checked: Mac app (Swift tests), disk image, Rust and core tests on macOS and Windows, reader, trivy, semgrep. The pending jobs had started (queued). Re-check before merge.
