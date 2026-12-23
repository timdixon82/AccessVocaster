# Questions

Q1 Licence. Q2 Visibility. Q3 Mockup. Q4 Hardware. Q5 Order. Q6 Native core.

Q7 Licence: A Apache-2.0 (recommended, subject to Jed's derivation check), B MIT, C GPL-2.0-only for transport only.
Q8 First public commit excludes register-map.tsv, diagnostics/ and HANDOVER.md, with a hand-written capability table instead: A yes (recommended), B no.
Q9 Product name AccessVocaster and bundle identifier: A keep the name, new identifier (recommended), B rename to avoid Focusrite trademark.
Q10 Mute speech latency target under 300 ms: A accept (recommended), B other.
Q11 Windows VM tool and Windows licence: A you choose and supply, B I propose options.

Q12 Bundle identifier: A neutral one tied to the project name (recommended), B other.
Q13 README and DESIGN.md say "the author" and drop the MacBook model and your name: A yes (recommended), B no.

Q14 Brand: A native unbranded UI (recommended), B supply a brand file.
Q15 Repeating muted reminder tone 220 ms (mute/unmute cues stay under 200 ms): A yes (recommended), B cap at 200 ms.
Q16 Spoken word for unmuted state: A "live" (recommended, not misheard), B "unmuted".
Q17 Default hotkeys Control+Shift+Command+S (Mac), Ctrl+Alt+Shift+S (Windows): A accept (recommended), B you supply your JAWS-safe choice.

Q18 Exclude Bluetooth outputs from the 100 ms target, and measure gain from the end of its 180 ms settle: A yes to both (recommended), B no.
Q19 Minimum macOS 13: A yes (recommended), B other.
Q20 Tone and speech start together for mute and unmute: A together (recommended), B tone first.

Q21 Apple Developer ID signing and notarisation: A later, ad-hoc signing until first tested build (recommended), B now.
Q22 Mac app direct download only, no Mac App Store: A yes (recommended), B also App Store.
Q23 Global hotkeys user-set, unset by default: A yes (recommended; supersedes the Q17 defaults), B keep defaults.
