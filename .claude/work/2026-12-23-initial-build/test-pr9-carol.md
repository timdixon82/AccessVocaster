# Test report: pull request 9, step 4b audio

Tester: Carol. Branch origin/feature/step-4b-audio at 9a72f51. Tier 2. Date 2026-12-23.
Checked against step4-brief.md section 4 and design.md sections 2, 6, 7, 8 and 9. I used my own worktree (removed afterwards). No USB hardware was touched and the old VocasterFeedback app was not used.

## Verdict: pass, with four non-blocking findings and open hardware checks

## Commands and results

- cargo test --workspace --locked: every test result ok, no failures.
- cargo fmt --all -- --check: clean.
- cargo clippy --workspace --all-targets --locked -- -D warnings: clean.
- sh macos/build.sh test: "All Swift tests passed." Latency line: announcement callback to sink, median 0.001 ms, p99 0.002 ms (limit 5 ms).
- scripts/check-swift-audio-rules.sh: all PASS. scripts/test-check-swift-audio-rules.sh: all PASS.
- scripts/check-no-audio-files.sh (given the repository folder): PASS. Without a folder argument it prints "FAIL: no folder named", which is correct usage behaviour.
- scripts/check-rust-rules.sh and its test script: all PASS.
- Rust latency test (crates/accessvocaster-core/tests/latency.rs): 2000 runs through the real core, limit 20 ms at p99, and a self-test that the harness fails when over the limit. Passes.

## Coverage judgement

- Tone table versus design 6.2: matches. Mute 120 ms falling 880 to 587, unmute rising. Gain host 80 ms, guest 160 ms. Selected 70 and 170. Enhance pairs 100. Auto Gain start 100, result 150. Connected 180, disconnected 180, output resumed 100. All notes 300 to 1000 Hz, 5 ms raised-cosine fades, peak cap minus 3 dBFS. Tests check length, peak, zero ends, band, and measured frequency of the mute notes.
- Reminder tone: three 40 ms pulses with 60 ms gaps is 240 ms. The test allows up to 300 ms for it and under 200 ms for every other tone. Good. Design.md says 220 ms for the same pattern; the arithmetic in design.md is wrong, the code is right and inside the Q15 limit.
- Phrase table: about 208 whole phrases in render order (mute and live first, connection next, rest after). Gain 0 to 70 for each microphone, 142 phrases, tested. A Rust test pins the core's texts to the Swift catalog, so a wording change fails in one place. Deviations from design.md, all sensible: Auto Gain phrases name the microphone ("Host Auto Gain started."), connected phrase says "Host state unknown" where unknown. Design.md should be updated (existing task for Simon).
- "Live" wording: "Host live." and "Guest live." are in the catalog and pinned first. Not changed to "unmuted". The listening check is still open (hardware step below).
- Output loss and resume: tested through OutputManager with a null sink. Loss stops the engine, flushes, reports lost. Return restarts on the same UID only. Another device appearing does not start it. A configuration change rebuilds on the same device and never falls back. A real-core test proves choosing the first output does not say "Announcements resumed" and a genuine return says it once.
- No default-output fallback: the sink protocol cannot start without a UID; EngineSink sets the output unit device before start; grep rules block speak, NSSound, NSBeep, AudioServicesPlay, AVAudioPlayer, default-device lookups, AVAudioEngine outside EngineSink, and say without -o. No-output means no sink call (tested).
- Queue stall: core drops an announcement not reported done after 30 s (PLAY_LIMIT_MS) and a test covers a notice that is never reported done. See finding 2.
- Notice only done after spoken: tested in the player (done only after the completion, interrupted notice never done) and in core behaviour tests.
- Cache: key change rebuilds and removes old key folder, size bound, folder mode 0700, no file outside Caches, fallback to say after the write route fails twice, phrase that cannot be made is skipped and spoken live. Live synthesis when not cached: tone plays at once, speech follows through the same engine (tested).
- Latency test code: Rust (20 ms) and Swift (5 ms) harnesses present and passing. They cover software stages only. Nothing in the repository measures button press to sound on real hardware (see finding 4).

## Findings (non-blocking)

1. Vocaster output warning missing from the menu text. design.md section 2 item 6 says the Vocaster entry carries the suffix "warning: speech may be heard on calls or recordings". StatusText.outputItemTitle (macos/Sources/StatusText.swift) only adds the Bluetooth note. The confirmation alert carries the warning, so the brief's 4.1 item 4 is met, but VoiceOver users hear no warning in the list. Recommend Sean adds it (4c can do it with the menu rework). Also the menu item order is Speak status, Test announcement, Output; design has Output before Test. 4c.
2. Queue can wait up to 30 s in two cases. (a) EngineSink configuration change that restarts successfully (OutputManager.configurationChanged) flushes playback but does not tell the core, so the announcement in flight is never reported done. (b) Live speech that fails to render (AnnouncementPlayer.speakLive returns without done). Mute and unmute are unaffected because they interrupt. Other announcements wait until the 30 s limit. Recommend a short follow-up: report done (or report a lost then available) on those paths.
3. Speech voice and rate are fixed in 4b. The cache key uses the system language voice and the default rate (SpeechService.standard). The user's chosen voice, rate and volume arrive in 4c. So the fast-rate "live" listen cannot be done inside the app yet. The guide uses Terminal `say` for a rough fast-rate listen. Also live synthesis has no `say` fallback: a voice that cannot write buffers leaves uncached phrases (test announcement, status speech, untested-firmware notice) silent. The hardware step on first cache build will show whether this voice writes buffers.
4. No hardware latency probe. A button-press-to-sound number needs a loopback recording or video, which the repository does not provide. Suggest Sean adds a logging switch that records reader line received and buffer scheduled times. The guide uses a by-ear check and asks Tim to say "immediate", "slightly late" or "late".

Also noted: the "output lost" status line does not name the device (design 9 says "{name}"). Fine for privacy; update design.md.

VoiceOver sense of the text: menu lines read well. "Preparing voices. Until they are ready, speech may start a little late." is state first then consequence, good. "No output. Announcements are silent." good. Output entries read as the device name then, for Bluetooth, "Bluetooth: delay cannot be removed". The chosen item is marked by the menu check state, which VoiceOver reads as "checked". The Vocaster alert is a native alert with title "Use the Vocaster output?", the warning as text, Cancel as default and Escape, and "Use Vocaster output" as the other button; this suits VoiceOver. "Test announcement" is dimmed with no reason when there is no output; the status line above it gives the reason.

## Accessibility specialist recommendation

Dispatch screen-reader-lab on the status menu (macos/Sources/main.swift, rebuildMenu and outputMenuItem) and the Vocaster alert only if Tim's spot check in the guide reports repeats or silence. No automated axe-core or Pa11y target exists in this step (no web content).

<!-- TASK -->
- [ ] Add the Vocaster warning suffix to the Output menu entry for the Vocaster, and fix menu order to design.md section 2 `priority:medium` `owner:sean` `from:carol-pr9`
- [ ] Report done or output state to the core when the engine restarts on a configuration change, and when live speech fails to render, so the queue does not wait 30 s `priority:medium` `owner:sean` `from:carol-pr9`
- [ ] Add a logging switch that records reader-line-received and buffer-scheduled times, to support the hardware latency check `priority:low` `owner:sean` `from:carol-pr9`
- [ ] Fix reminder tone length (240 ms) and Auto Gain and connected wording in design.md `priority:low` `owner:simon` `from:carol-pr9`
<!-- /TASK -->

## Content for docs/evidence/audio-test-guide.md (Sonja to commit)

The text below starts at the H1 line and ends at the line "End of guide".

# Audio test guide for step 4b

This guide is for Tim. It uses the keyboard only and is written for VoiceOver. It checks the sound side of AccessVocaster on your own Mac and Vocaster Two. The app only reads the Vocaster. Nothing in this guide changes a setting on the device. It is safe to stop at any step: press Command and Q in the app, or close Terminal. Do the steps in order. Write down what you heard or press the result keys the guide names; there is no result file.

## Before you start

1. Close Vocaster Hub and any app that uses the Vocaster.
2. Turn the Mac volume down to about one third before any sound. The app has no volume control yet and plays at a fixed level.
3. Open Terminal. Go to the repository folder.
4. Build the app: type `sh macos/build.sh` and press Return. It ends by printing `build/AccessVocaster.app`. It needs libusb from Homebrew, as in the step 3 guide.
5. For a fresh start, remove the app's own saved items. Type `rm -r ~/Library/Caches/org.accessvocaster.app` and press Return. Then type `defaults delete org.accessvocaster.app` and press Return. Either may say the item does not exist. That is fine. These touch only AccessVocaster's own data.
6. Have your chosen output ready: wired headphones or speakers, and the Mac's built-in speakers.
7. Plug in the Vocaster Two.

Expected: the build finishes with no error and prints the app path.

## Step 1: Start the app and watch the Preparing voices line

1. Type `open build/AccessVocaster.app` and press Return. The app has no window and no Dock icon. It lives in the menu bar.
2. Move to the status menus: press Control and F8, or turn on VoiceOver and press Control Option M. Use Right and Left arrows until VoiceOver says "AccessVocaster" followed by a state. Press Return or Down arrow to open the menu.
3. Listen to the first lines. Press Down arrow one line at a time. Press Escape to close.

Expected: no sound plays, because no output is chosen. The label starts "AccessVocaster, no output." The first menu line says "No output chosen. Announcements are silent." A line says "Preparing voices. Until they are ready, speech may start a little late." The line is dimmed text. Items are read once each, in order, with no repeats.

Write down: any line read twice, out of order or without its meaning.

## Step 2: First speech cache build

1. Leave the app running. Every minute or so, open the menu again (the step 1 keys) and listen for the "Preparing voices" line.
2. Note about how long it takes to go away. Expect from under a minute to a few minutes; about 208 short phrases are made.
3. When it is gone, close the menu with Escape.

Expected: the Preparing voices line disappears and does not come back. No sound plays during the build. No window opens. Nothing is made outside your own Caches folder.

If the line never goes away after ten minutes, stop and note it. That means the voice could not make phrases. The app still works with tones, and phrases are spoken live if they can be.

## Step 3: VoiceOver on the Output submenu

1. Open the menu. Press Down arrow to the item "Output" and press Right arrow to open its list.
2. Press Down arrow through the list.

Expected: the first entry says "No output. Announcements are silent." and is read as checked. Each other entry is a device name. A Bluetooth device ends with "Bluetooth: delay cannot be removed". Known gap: the Vocaster's own entry does not yet say "warning" in the list. The warning is in the alert in step 4.

Write down: any entry read twice, with no name, or in a confusing order.

## Step 4: The Vocaster confirmation alert

1. In the Output list, choose the Vocaster's own output entry. Press Return.
2. An alert opens. Listen to what VoiceOver reads.
3. Press Escape.

Expected: VoiceOver says the title "Use the Vocaster output?" and the text "Announcements sent here may be heard by people on your call or in your recording." The buttons are "Cancel" and "Use Vocaster output". Cancel is the default and is what Return and Escape choose. After Escape, no sound plays and the output is still "No output".

Do not choose "Use Vocaster output" in this test.

## Step 5: Choose a real output and play the test announcement

1. Open the Output list and choose your wired headphones or speakers. Press Return. No sound is expected now.
2. Open the menu and press Down arrow to "Test announcement". Press Return.

Expected: no "Announcements resumed" after choosing. After the test, you hear "This is a test announcement." on the chosen output only, and nothing from the Mac's other speakers. It is spoken live, so a small delay is normal. If you hear nothing, note it.

## Step 6: Hear "Host live." and "Guest live."

1. Make sure the Vocaster is connected and the app says Host and Guest states in the label.
2. Press the Host mute button on the Vocaster to mute, then to unmute. Listen. Do the same for Guest.
3. Repeat several times, quickly and slowly.

Expected: each mute plays a falling pair of notes and says "Host muted." Each unmute plays a rising pair and says "Host live." Guest likewise. "Live" is heard as "live" (the short i, as in "give") and not as "lived" or "leave".

Fast rate: this build fixes the speech rate at the system default, because the speech settings come in the next step. For a rough fast listen, open Terminal and type `say -r 300 "Host live."` then `say -r 300 "Guest live."`, pressing Return after each. This plays on your Mac's default output, not through AccessVocaster, and uses the system voice, which may differ slightly from the app voice. Then type `say -r 220 "Host muted."` to compare with "muted".

Write down: heard clearly yes or no, at usual and at fast rates. If "live" is misheard, the planned fallback is "unmuted" after a short pause.

## Step 7: Tone and speech together

1. Press mute and unmute on the Host mic several times.
2. Change the gain dial a little and let go. Listen to the gain tone and phrase.

Expected: the tone and the words start at the same moment. The tone is quieter than the words. The words are easy to understand. Write down one of: clear, hard to follow, or tone covers the words. If hard, the team will switch to tone first and then speech by changing one setting.

## Step 8: Delay, wired and built-in

1. With the wired output chosen, press Host mute and listen for the time from your press to the first sound.
2. Open the menu and choose the Mac's built-in speakers. Press Return. Repeat the press.
3. Do the same with Bluetooth if you have it, only to confirm the Output list says the delay cannot be removed.

Expected: the tone follows your press at once, with no gap you can notice. Write down for each output: immediate, slightly late, or late. The speech after a tone may be a moment behind the tone while voices are still being prepared. There is no stopwatch in this build, so this is a by-ear check. A measured number needs a recording and will be set up separately.

## Step 9: Unplug the chosen output

1. Choose your wired headphones or a USB output you can safely unplug. Make sure the Mac's built-in speakers are NOT the chosen output.
2. Press Host mute once to confirm you hear it.
3. Unplug the chosen output.
4. Press Host mute and unmute on the Vocaster.
5. Open the menu and listen to the first line.
6. Plug the output back in. Wait a few seconds. Press mute once.

Expected: after unplugging, nothing is heard anywhere, including the built-in speakers. The label says "AccessVocaster, output lost." and the first menu line says "Output lost. Announcements stopped." After you plug it back in, you hear "Announcements resumed." once, then mute works again. This is the key check: no speech or tone must ever reach the Mac's default speakers.

If anything plays on the built-in speakers, stop and note exactly when.

## Finish

1. Press Control and F8 (or Control Option M), go to the AccessVocaster item, open the menu, and press Down arrow to "Quit AccessVocaster". Press Return. You can also press Command and Q with the menu open.
2. To reset everything, repeat the two commands in Before you start, step 5.

Send the notes for each step to Sonja: what you heard, and any line read twice, in the wrong order or silent.

End of guide

## Re-test at d395149: final verdict

Verdict: pass. All four findings are fixed. No blocking issues.

- cargo test --workspace --locked: all results ok. sh macos/build.sh test: "All Swift tests passed" (latency median 0.000 ms, p99 0.001 ms).
- Finding 1: the Vocaster entry now ends with "warning: speech may be heard on calls or recordings" (StatusText.outputItemTitle); Output now comes before Test announcement in main.swift.
- Finding 2: a configuration-change restart calls replayCut, so the cut announcement plays and is reported done. Live speech that cannot be made now releases the queue, except the untested-firmware notice, which waits until heard. Tests cover both paths.
- Finding 3: live speech now falls back to say, and say has a 15 s timeout, with a test for a hung say.
- Finding 4: --latency-probe added. It measures software only (player to engine hand-off), logs no text or device ids, and prints one line on quit. The guide states it leaves out device and Bluetooth delay.
- Guide read as Tim would: one heading per step, keyboard only, expected results given, safe to stop, no em dashes or en dashes, plain language. The guide's Step 3 and Step 8 text matches the code.
- Minor (non-blocking): the guide intro says "press the result keys the guide names", but no keys are named. Remove that phrase. Hardware listening checks stay with Tim.
