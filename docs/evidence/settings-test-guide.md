# Settings, menu and hotkey test guide

Keyboard only. VoiceOver on. Every step is safe to stop after. Nothing here touches the Vocaster.

## Step 1. Start the app

For a fresh start, quit the app first: a menu bar app that is still running only comes to the front when you open it again, and it can write its settings back. Choose Quit in its menu and wait until it has gone. Then, in Terminal, type `rm -r ~/Library/Application\ Support/AccessVocaster` and press Return. It may say the folder does not exist. That is fine. The easier way, with the app running, is the menu item Reset all settings to defaults: open the menu, then press Down Arrow to it, press Return, then choose Reset all settings in the alert. Return alone should choose Cancel, but only a VoiceOver run can confirm that Cancel is the default button, so check it by pressing Return once and hearing that nothing is reset. The Welcome window then opens at once.

Open the AccessVocaster build. Expected: no window at first sound; the Welcome window opens once, with keyboard focus on its heading. VoiceOver reads the title "Welcome to AccessVocaster", then three short paragraphs. Report anything read twice.

## Step 2. Welcome buttons

Press Tab. Expected: "Choose output" then "Close". Press Escape to close. Safe to stop.

## Step 3. Reach the menu bar item

Press Control Option M. Move to the AccessVocaster item. Expected label: "AccessVocaster, no output" or similar, name first, then the state, read once. Report if it is read twice.

## Step 4. Walk the menu

Open the item and press Down Arrow through the menu. Choose Help to confirm it opens the Help window, then reopen the menu and choose Welcome to confirm it reopens the Welcome window. Expected order: status line, Speak status, Announcements, Reminder while muted, Output, Test announcement, Clear and rebuild spoken phrases, Settings, Reset all settings to defaults, Help, Welcome, About, Quit. Each is read with its state first. Press Escape to close.

## Step 5. Open Settings

Press Command Comma. Expected: Settings opens. (Open help in Settings opens the Help window; Help in the menu bar menu also opens the Help window; Welcome in that menu opens Welcome.) Press Tab through it. Expected order: Announcement output, Play test announcement, Voice, Test voice, Speech rate, Speech volume, Tone volume, Play tones, Speak announcements, the event check boxes, Gain announcements group with Host gain and Guest gain, reminder controls, the three shortcut recorders each followed by Clear, Launch at login, Open help, Open privacy notice. Each control should say its role and value once.

## Step 6. Choose an output

Choose Speakers or headphones, not the Vocaster. Expected: a test announcement, then "Ready." Both play only for the first output you choose after first launch. Do not choose the Vocaster output unless you want to see the confirmation sheet "Use the Vocaster output?": Cancel is the default and Escape cancels.

## Step 7. Voice, rate and volume

Press Test voice. Use arrow keys on Speech rate. Expected value read as a percentage, such as "105 percent", moving in steps of five. Volume sliders stop at 100.

## Step 8. Reminder interval

Go to Interval in seconds and type 4, then Tab. Expected: the value stays and the window says "The interval was not changed. Use a whole number from 5 to 120." Type 45 and Tab. It applies. The menu then reads "Reminder while muted: every 45 seconds" only if the reminder box is ticked.

## Step 9. Set a hotkey

Focus the Speak status shortcut field. Expected: "Speak status shortcut, shortcut recorder, none". Press Return or Space to start recording. Expected value while recording: "recording". Press Control Shift Command S. Expected value: "Control Shift Command S". Tab always leaves the recorder, also while recording, and is never recorded. Safe to stop.

## Step 10. Refused hotkeys

On the next recorder press the letter A alone. Expected: text says it needs a modifier and the value stays "none". Press Control Option A. Expected: text says Control and Option together are the VoiceOver keys. Press Escape while recording to cancel. Press Tab and Shift Tab while recording: focus moves on and nothing is recorded.

## Step 11. Use the hotkey

Close Settings. Switch to another app. Press Control Shift Command S. Expected: the status is spoken on your chosen output. No permission prompt should appear. If one appears, stop and report it.

## Step 12. Clear and collision

Back in Settings, press Clear next to the shortcut. Expected value "none". Set the same combination on two actions. Expected: the second is refused with text.

## Step 13. Launch at login

The box starts off when nothing is registered. Tick Launch at login. Expected: value "on", or, with approval pending, the box stays on and its value reads "requires approval"; the help text says to open System Settings, choose General, then Login Items. There is no mixed state. To confirm: log out and in, and check the app starts. Untick it afterwards. Safe to stop.

## Step 14. Restart check

Quit and reopen. Expected: output, voice, rate, volumes and the shortcut are still set, and no Welcome window opens (the seen flag is stored). An output chosen in the old version is carried over once.

## What to report

Anything read twice, read out of order, or read without a value.
