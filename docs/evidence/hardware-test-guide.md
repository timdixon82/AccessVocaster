# Hardware test guide

This guide is for Tim. It works with the keyboard only and is written to be read by VoiceOver. It runs `scripts/hardware-test.sh`, which starts the reader program and reads its lines. The script never changes a setting on the Vocaster. It reads state only. Starting a session sends a few write transfers that do not change any setting. It is safe to stop at any time: press Control and C, and the result so far is kept.

## Before you start

You need a Mac with the Vocaster Two, its USB cable, and Terminal. Vocaster Hub and any audio program that uses the Vocaster must be closed.

1. Open Terminal and go to the repository folder.
2. Install libusb once: `brew install libusb pkgconf`.
3. Build and stage the reader: `bash scripts/check-reader-release.sh`. It prints PASS lines and ends with the folder it staged under. It runs the reader only with `--help` and with a bad option, so it does not touch the Vocaster.
4. Optional rehearsal with no hardware: `cargo build -p vocaster-reader --features sim`, then `bash scripts/hardware-test.sh --dry-run`. It answers its own prompts and writes no result into the repository.

## Running the test

Run `bash scripts/hardware-test.sh`. There are 12 steps. Each step:

1. Says the step number and what to do.
2. Says the text it expects to see.
3. Waits for you to press Return.
4. Watches the reader and prints each change as a short sentence beginning "reader says".
5. Asks: "Did it match? Type y for yes, n for no or s to skip, then Return."

Mic 1 is Host and Mic 2 is Guest. The result file is kept as far as it got if you stop.

## The steps

### Step 1: Close Hub and any audio program

Plug in the Vocaster.

### Step 2: Start the reader

Expect "connected" and the firmware number.

### Step 3: Mic 1 mute

Press the button on microphone 1, then again. Expect "Mic 1 muted" within a second, then "Mic 1 live".

### Step 4: Mic 2 mute

Do the same as step 3 for microphone 2.

### Step 5: Mic 1 gain

Turn it up a few steps, then down. Expect the gain number to change and settle.

### Step 6: Mic 2 gain

Do the same as step 5 for microphone 2.

### Step 7: Selection, Enhance and Auto Gain, if your unit has them

Type s at the question for any it lacks.

### Step 8: Unplug the cable and wait five seconds

Expect "disconnected" and state unknown. Plug it back in. Expect "connected" within five seconds.

### Step 9: Open Vocaster Hub

Expect "busy" with a plain sentence. Quit Hub. Expect "connected" again within ten seconds.

### Step 10: Audio while the reader opens and closes

Play music through the Vocaster and record from it. Press Return to run 100 open and close cycles. Listen and check the recording for any dropout. The script asks: "Was the music and the recording free of any dropout, click or gap?" Type y for yes if you heard none, n if you heard one.

Each cycle waits 2 seconds after the previous stop, starts the reader, and waits up to 5 seconds for a first snapshot. It then stops the reader with SIGINT, and with SIGTERM if the reader is still running 1 second later. A healthy reader releases the USB interface and exits by itself on either. The whole step takes about six minutes.

At the end the script prints how many cycles reached connected. For each cycle that did not, it prints the last fault code the reader gave (for example timeout, or none if the reader printed no fault). Send those counts back with the result file. A cycle can fail and later cycles can still succeed, because the reader now retries a failed start by itself after 1, 2, 4, 8, then every 10 seconds.

### Step 11: Kill the reader

The script stops the reader hard and starts a new one, as the app will. Expect "Reader restarted" once, within four seconds. The words "Reader restarted" come from the script, not from the app. The real supervision logic is tested in continuous integration with a fake reader. This step shows only that a killed reader frees the device and a new one can claim it.

### Step 12: Finish

The script prints where the result file is.

## Things the hardware must settle

The simulated tests cannot answer these. Please note anything odd in step 2 to 9. If step 2 never connects, tell Jacob and Jed first.

- No notification bit is confirmed to mean a register group. Every group is read every 25 milliseconds. Bit 0 (reply ready) is used only to know a reply is waiting.
- Whether the signed app will need the USB entitlement is not tested here.

## The result file

The file is `docs/evidence/hardware-test-result-<date and time>.txt`. It holds the step numbers, a pass, fail or skipped result for each, the reader version and the firmware number. It holds no serial number, Bluetooth address or device name. Jed scans it before it is committed or pasted anywhere. Do not paste the script's screen output into a pull request unless Jacob or Jed has checked it.
