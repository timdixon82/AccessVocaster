# Spike: repeating the selection notice

## Question

Tim: the app says "Host selected" or "Guest selected" only on the first press. He wants the notice repeated when a selection button is pressed again.

## Short answer

1. Alternating Host, Guest, Host is not a bug. Every change is announced.
2. Pressing the already-selected button changes nothing the app reads. Today there is no signal, so a repeat cannot be detected.
3. Whether the device gives any signal is unknown. A read-only experiment can find out.

## How the core decides to announce selection

- The reader polls three registers every 25 ms and prints a snapshot line only when the parsed snapshot differs from the last one (`crates/vocaster-reader/src/machine.rs`, `emit_snapshot`).
- The core compares the old and new snapshot. If `selection` differs it raises one Selected event (`events.rs`, `changed(p.selection, n.selection)`). Equal values raise nothing.
- The policy turns the event into "Host selected." or "Guest selected." unless `announce_selection` is off (`policy.rs`).
- There is no cooldown and no timed dedupe.
- The only coalescing is the queue rule: a newer announcement replaces a queued, not yet playing, one in the same group (`SupersedeGroup::Selection`). It never drops the one currently playing.

## Simulated test result

I ran a scratch test in a read-only worktree of origin/main. It was deleted afterwards and nothing was committed.

- Host to Guest to Host to Guest to Host, each step one second after a drain: announced every time (Guest, Host, Guest, Host).
- The same value sent again (Host while Host): no announcement.
- Guest then Host sent back to back before anything played: only "Host selected." plays. This is the queue replacement rule, and is harmless because the reader polls every 25 ms, so a human cannot flip faster than one snapshot.

So the reported behaviour matches a press on the already-selected mic, which changes no value.

## Does any value the reader reads move on a press?

Unknown from the code and the facts page. What is known:

- The panel read covers 27 bytes from offset 0x9C. Only byte 0 (phantom), bytes 3 and 4 (gain) and byte 18 (selection) are used. The other 23 bytes are read and thrown away.
- The git-ignored register map names fields inside that same read: byte 17 (offset 0xAD, "available0"), byte 19 (0xAF, "FCPStateEventTrigger", also marked as written to the device, so likely a command trigger and not a press counter), and bytes 20 to 26 (LED colour, LED index, DSP preset). None is documented as a press counter. These names are unverified guesses, and the facts page does not list them.
- Even if one of those bytes moved, the reader would not report it, because it prints only when the parsed snapshot changes.
- The notification endpoint: `NOTIFICATION_MAP` is empty, so the reader ignores notification bits other than "reply ready". A press might raise a notification bit. We have never looked.
- Outside the current read, the register map lists `potValue` (0x76, probably the knob), `powerCycleCounter` (0x78) and `currentFrontPanelState` (0xAE, which is byte 18, the selection we already read). No press counter is named anywhere.

Conclusion: no known signal. A press on the selected mic may well be invisible to us.

## Safe hardware experiment (read only)

A ready tool exists. `inputs/diagnostics/observe.c` (git-ignored work folder, read-only, never committed) reads the operational registers (0x31 to 0x3E4, skipping name and Bluetooth address), compares each poll with the last, and prints every changed byte as `offset:old->new`. It also prints any notification bit other than "reply ready". Its header says: no configuration writes, no driver detach, no audio claim. Its command filter allows only commands 0, 2 and the read-data command.

Steps for Tim, with the Mac app quit so the reader is not holding the interface:

1. Build observe.c with libusb and run it. Wait for "Baseline captured; ready".
2. Press Host's selection button once when Guest is selected. Expect `0ae:01->00` and a flip. This proves the logger works.
3. Press the already-selected button five times, about one second apart. Note the count aloud or write it down.
4. Press Guest's button five times the same way.
5. Press with the knob or buttons you do not care about once, as a control (gain knob turn), to see what a normal change looks like.
6. Stop with Control-C and send the output.

Reading the result:

- Any line appearing on step 3 or 4 (a changed byte or a notification mask) is a usable signal. A counter that rises per press is ideal.
- Nothing at all means the device gives no signal for a no-change press through the registers we may read.

Limits to state to Tim:

- observe.c polls every 250 ms. A flag that is set and cleared faster could be missed. If step 3 is silent, repeat with a shorter sleep (the `sleep_ms(250)` line) of 25 ms to match the reader.
- It does not read the interrupt endpoint between polls, so a notification outside a reply wait is also missed. A short extra step in the tool can listen on the endpoint in a loop. That would still be read only.

An alternative that stays inside the repo is a hidden reader option that prints the raw 27 panel bytes and notification masks on change. That is a Rust change and counts as a feature, so it needs a brief and Jed's review. Not needed for the first experiment.

## Recommended next step

1. Run the experiment above (no code change).
2. If a signal appears: brief Sean to add it to the facts page (Jed signs), parse it in the protocol crate, add an event that bypasses the change check, and a setting-aware repeat of the selection notice.
3. If there is no signal: tell Tim plainly this cannot be done with the read-only protocol. Offer the nearest alternative: a keyboard shortcut or menu command in the app that speaks the current selection on demand ("Say selection"). The core already builds that text for the status line (`api.rs`, "Host selected.").
4. Related request in the same message, a clear or regenerate cached notifications command, is separate and is already on a branch (`clear-speech-cache`).
