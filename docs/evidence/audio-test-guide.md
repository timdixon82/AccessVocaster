# Audio test guide for step 4b

This guide is for Tim. It uses the keyboard only and is written for VoiceOver. It checks the sound side of AccessVocaster on your own Mac and Vocaster Two. The app only reads the Vocaster. Nothing in this guide changes a setting on the device. It is safe to stop at any step: press Command and Q in the app, or close Terminal. Do the steps in order. Write down what you heard; there is no result file.

## Before you start

1. Close Vocaster Hub and any app that uses the Vocaster.
2. Turn the Mac volume down to about one third before any sound. The app has no volume control yet and plays at a fixed level.
3. Open Terminal. Go to the repository folder.
4. Build the app: type `sh macos/build.sh` and press Return. It ends by printing `build/AccessVocaster.app`. It needs libusb from Homebrew, as in the step 3 guide.
5. For a fresh start, first quit the app if it is running (choose Quit in its menu and wait until it has gone), because opening a running menu bar app only brings it forward. Remove the app's settings: type `rm -r ~/Library/Application\ Support/AccessVocaster` and press Return. The easier way, with the app running, is the menu item Reset all settings to defaults (Return alone chooses Cancel). It does not clear saved speech. Then remove the app's other saved items. Type `rm -r ~/Library/Caches/org.accessvocaster.app` and press Return. Then type `defaults delete org.accessvocaster.app` and press Return. Either may say the item does not exist. That is fine. These touch only AccessVocaster's own data.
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

### Clear and rebuild the spoken phrases

1. After the build is done, choose an output (see step 5) so you can hear speech. Open the menu and press Down arrow to "Clear and rebuild spoken phrases", just after "Test announcement". Press Return.
2. Open the menu again straight away. Listen for the "Preparing voices" line, and for the item now reading "Clear and rebuild spoken phrases: unavailable while voices are being prepared". Close the menu with Escape.
3. Change a gain or press Speak status while it builds. Tones must still play. Speech may start a little late.
4. When the build ends, VoiceOver says "Spoken phrases rebuilt." No sound plays for it. Open the menu: the line is gone and the item is on again.

Expected: any speech playing stops when you press the item. The item cannot be used twice at once. The settings file is not changed.

Write down: no spoken completion, the item still on during the build, or tones going silent.

## Step 3: VoiceOver on the Output submenu

1. Open the menu. Press Down arrow to the item "Output" and press Right arrow to open its list.
2. Press Down arrow through the list.

Expected: the first entry says "No output. Announcements are silent." and is read as checked. Each other entry is a device name. A Bluetooth device ends with "Bluetooth: delay cannot be removed". The Vocaster's own entry ends with "warning: speech may be heard on calls or recordings". The full warning is also in the alert in step 4.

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

Expected: the tone follows your press at once, with no gap you can notice. Write down for each output: immediate, slightly late, or late. The speech after a tone may be a moment behind the tone while voices are still being prepared. This is a by-ear check. For a software-only number, start the app from Terminal with `build/AccessVocaster.app/Contents/MacOS/AccessVocaster --latency-probe`, press mute and unmute several times, then quit. One line of numbers is printed. It leaves out the output device and Bluetooth delay, which only a recording can measure.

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
