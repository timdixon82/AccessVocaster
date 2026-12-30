# Test report: PR 19, first-run fallback and Reset all settings

Head 6f66949. Reviewed from the diff and the read-only worktree. Verdict: pass, with notes.

## Checks

CI: all pass except rust, the disk image and the Mac app Swift tests, which were still pending when read. Re-read them before merge.

## Findings from the code

- Menu item: "Reset all settings to defaults", after Settings and before Help; disabled until the core starts. Matches the updated order in the settings guide and the menu test.
- Alert: warning style, title "Reset all settings to defaults?", plain message text, no em dashes. Buttons in order Cancel, then "Reset all settings". The first button is the default, so Return and Escape both cancel. The second is marked destructive. Reading order: title, message, then buttons.
- After confirm: speech is flushed, settings and login item are reset, the menu rebuilds, the Welcome window opens through the existing show path (heading focus is that window's existing behaviour).
- Failure alerts have one Close button and clear text. A login item failure is reported after the reset.
- Fallback: if the Welcome window is not visible, a text line "The welcome window could not open. Choose Welcome in this menu." appears in the menu. It is recomputed on each Welcome open, so it clears.
- Nothing is spoken by the reset itself. No double speech is visible from the code. The first-run test announcement and "Ready." happen later, after an output is chosen, as before.
- Guides: commands are correct (`rm -r ~/Library/Application\ Support/AccessVocaster`, cache and defaults commands). Keyboard-only, no em dashes, quit-first reason is explained.
- Swift tests: first-run (missing folder, stored seen flag after restart) and reset (all defaults, hotkeys, login item on, off, refusing, core refusing, file permissions 0600, size cap, menu disabled before start) all use `tmp` (a UUID folder under the system temporary directory) and a fake login item.

## Gaps (not blocking)

1. No test for the fallback menu line (welcomeProblem true gives the line). Suggest a one-line check.
2. Settings guide step 1: "press Down Arrow to it" does not say which menu. Suggest "open the menu, then press Down Arrow".
3. The alert text and Cancel default are untested in code (AppKit); covered only by the manual run.

## Only Tim's VoiceOver run can confirm

- The alert is read as title, message, buttons, and Return alone cancels.
- Focus returns sensibly after Cancel.
- Welcome opens after confirm with focus on the heading, read once, not twice.
- The destructive button is announced as such.
- Nothing is spoken twice after reset, including the first-run test announcement.
- The fallback line can only be seen by forcing a window failure.
