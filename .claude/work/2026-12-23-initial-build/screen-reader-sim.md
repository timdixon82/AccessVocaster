# Screen-reader simulation of design.md

Static simulation only. Real speech output is unverified and needs hands-on testing.

## Findings for Simon and Sean

1. High. The menu bar label is long and varies by state. Shorten it and put the state first after the app name.
2. High. The Output group has no ordered focus rule. Tie the Vocaster warning text to the output pop-up with an accessibility description.
3. High. The word "live" may be mispronounced or misheard (for example "Host lived"). Test real voices. Alternatives: "on" and "off", or "unmuted" with a pause.
4. Medium. "Muted reminder" appears in the menu and in Settings. Give the two different names.
5. Medium. Host gain and Guest gain controls need a group role.
6. Medium. "Launch at login" has duplicate static text, so it is read twice.
7. Medium. The shortcut recorder needs a role and a value, for example "Shortcut recorder, Control Shift Command S".
8. Medium. "Host Enhance on" is ambiguous. Use "Host Enhance is on".
9. Low. Tab order is otherwise sensible. Choose output on the welcome window is the right default.
10. Low. JAWS may read the tray tooltip only on hover, not on focus. Verify.
