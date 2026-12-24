#!/usr/bin/env bash
# hardware-test.sh: a guided test of the reader against a real Vocaster Two.
# Plain text prompts, one step at a time. Each step waits for Return, shows
# what the reader reports as text, and asks whether it matched. No colour, no
# menu, no mouse. The script only starts the reader and reads its lines: it
# never changes a setting on the device. The result file holds step numbers and results,
# the reader version and the firmware number, and no serial number, Bluetooth
# address or device name.
#
# Usage:
#   bash scripts/hardware-test.sh              (real hardware, Tim's run)
#   bash scripts/hardware-test.sh --dry-run    (simulated transport, no hardware)
#
# Environment: READER sets the reader path. The default is the staged release
# reader from scripts/check-reader-release.sh. The dry run needs a reader
# built with the sim feature (cargo build -p vocaster-reader --features sim).
#
# Written for bash 3.2, the version that ships with macOS.

set -u

dry=0
case "${1:-}" in
  --dry-run) dry=1 ;;
  "") ;;
  *) echo "Usage: bash scripts/hardware-test.sh [--dry-run]"; exit 2 ;;
esac

root="$(cd "$(dirname "$0")/.." && pwd)"
if [ "$dry" -eq 1 ]; then
  reader="${READER:-$root/target/debug/accessvocaster-reader}"
  scenario="$root/fixtures/reader-scenarios/connect.scn"
  results_dir="$(mktemp -d)"
else
  reader="${READER:-$root/target/reader-stage/Helpers/accessvocaster-reader}"
  results_dir="$root/docs/evidence"
fi
if [ ! -x "$reader" ]; then
  echo "The reader program was not found at: $reader"
  if [ "$dry" -eq 1 ]; then
    echo "Build the test reader first: cargo build -p vocaster-reader --features sim"
  else
    echo "Build it first: brew install libusb pkgconf, then bash scripts/check-reader-release.sh"
  fi
  exit 2
fi

work="$(mktemp -d)"
out="$work/reader-out.txt"
err="$work/reader-err.txt"
: > "$out"
result_file="$results_dir/hardware-test-result-$(date -u +%Y%m%d-%H%M%S).txt"
reader_pid=""
total=12

cleanup() {
  stop_reader
  rm -rf "$work"
  if [ "$dry" -eq 1 ]; then rm -rf "$results_dir"; fi
}
trap cleanup EXIT
trap 'echo; echo "Stopped. Partial results are in $result_file"; exit 130' INT TERM

say() { printf '%s\n' "$*"; }

# --- Reader control -------------------------------------------------------

start_reader() {
  : > "$out"
  : > "$err"
  processed=0
  prev_snap=""
  if [ "$dry" -eq 1 ]; then
    "$reader" --scenario "$scenario" > "$out" 2> "$err"
    reader_pid=""
  else
    # An empty environment, as the app will start it.
    env -i "$reader" > "$out" 2> "$err" &
    reader_pid=$!
  fi
}

# Ask the reader to stop: SIGINT first, then SIGTERM if it is still running
# after 1 second. (The app sends SIGTERM, waits 1.5 seconds, then SIGKILL.) The reader should release the USB interface
# and exit by itself on either.
stop_reader() {
  if [ -n "${reader_pid:-}" ]; then
    kill -INT "$reader_pid" 2>/dev/null
    s=0
    while [ "$s" -lt 10 ] && kill -0 "$reader_pid" 2>/dev/null; do
      sleep 0.1
      s=$((s + 1))
    done
    kill -TERM "$reader_pid" 2>/dev/null
    wait "$reader_pid" 2>/dev/null
    reader_pid=""
  fi
}

reader_alive() {
  [ -n "${reader_pid:-}" ] && kill -0 "$reader_pid" 2>/dev/null
}

# --- Turning reader lines into plain text ---------------------------------

field() { # field <line> <key>: the raw value of a key in a flat JSON line
  printf '%s' "$1" | sed -n "s/.*\"$2\":\([^,}]*\).*/\1/p" | tr -d '"'
}

mute_word() {
  case "$1" in
    true) echo "muted" ;;
    false) echo "live" ;;
    *) echo "state unknown" ;;
  esac
}

onoff() {
  case "$1" in
    true) echo "on" ;;
    false) echo "off" ;;
    *) echo "unknown" ;;
  esac
}

phrase() { # phrase <key> <value>: one changed field as a short sentence
  case "$1" in
    mute_host) echo "Mic 1 $(mute_word "$2")." ;;
    mute_guest) echo "Mic 2 $(mute_word "$2")." ;;
    gain_host) echo "Mic 1 gain $2." ;;
    gain_guest) echo "Mic 2 gain $2." ;;
    enhance_host) echo "Mic 1 Enhance $(onoff "$2")." ;;
    enhance_guest) echo "Mic 2 Enhance $(onoff "$2")." ;;
    auto_active_host) echo "Mic 1 Auto Gain active $(onoff "$2")." ;;
    auto_active_guest) echo "Mic 2 Auto Gain active $(onoff "$2")." ;;
    selection) echo "Selection $2." ;;
  esac
}

keys="mute_host mute_guest gain_host gain_guest enhance_host enhance_guest auto_active_host auto_active_guest selection"
processed=0
prev_snap=""

report_line() { # report_line <line>: print what is new, as short text
  local line="$1" code k old new text
  case "$line" in
    *'"kind":"fault"'*)
      code=$(field "$line" code)
      case "$code" in
        not_found) say "  reader says: disconnected. State unknown." ;;
        busy) say "  reader says: busy. Another program, probably Vocaster Hub, holds the device." ;;
        *) say "  reader says: fault $code. State unknown." ;;
      esac
      prev_snap="" ;;
    *'"kind":"snapshot"'*)
      if [ -z "$prev_snap" ]; then
        say "  reader says: connected, firmware $(field "$line" firmware). $(phrase mute_host "$(field "$line" mute_host)") $(phrase gain_host "$(field "$line" gain_host)") $(phrase mute_guest "$(field "$line" mute_guest)") $(phrase gain_guest "$(field "$line" gain_guest)") $(phrase selection "$(field "$line" selection)")"
      else
        for k in $keys; do
          old=$(field "$prev_snap" "$k")
          new=$(field "$line" "$k")
          if [ "$old" != "$new" ]; then
            text=$(phrase "$k" "$new")
            say "  reader says: $text"
          fi
        done
      fi
      prev_snap="$line" ;;
  esac
}

pump() { # print every reader line not shown yet
  local total line
  total=$(grep -vc '"kind":"heartbeat"' "$out")
  while [ "$processed" -lt "$total" ]; do
    processed=$((processed + 1))
    line=$(grep -v '"kind":"heartbeat"' "$out" | sed -n "${processed}p")
    report_line "$line"
  done
}

firmware_seen() {
  local line
  line=$(grep '"kind":"snapshot"' "$out" | tail -n 1)
  if [ -n "$line" ]; then field "$line" firmware; fi
}

watch_for() { # watch_for <seconds>: print each change as it happens
  local ticks i
  if [ "$dry" -eq 1 ]; then
    pump
    return
  fi
  ticks=$(($1 * 5))
  i=0
  while [ "$i" -lt "$ticks" ]; do
    pump
    sleep 0.2
    i=$((i + 1))
  done
  pump
  say "  Watch time is over."
}

# --- Prompts ---------------------------------------------------------------

wait_return() {
  if [ "$dry" -eq 1 ]; then return; fi
  read -r _ || exit 1
}

ask_match() { # ask_match [question]; sets $answer to y, n or s
  say "${1:-Did it match?} Type y for yes, n for no or s to skip, then Return."
  if [ "$dry" -eq 1 ]; then answer=y; say "  (dry run answers y)"; return; fi
  while true; do
    read -r answer || exit 1
    case "$answer" in
      y|n|s) return ;;
      *) say "Please type y, n or s, then Return." ;;
    esac
  done
}

record() { # record <step> <title> [question]
  ask_match "${3:-}"
  case "$answer" in
    y) r=pass ;;
    n) r=fail ;;
    *) r=skipped ;;
  esac
  printf 'step %s: %s: %s\n' "$1" "$2" "$r" >> "$result_file"
  say "Recorded: step $1 $r."
  say ""
}

begin() { # begin <n> <title>
  say "Step $1 of $total: $2"
}

# --- Result file header ----------------------------------------------------

mkdir -p "$results_dir"
{
  echo "AccessVocaster hardware test result"
  if [ "$dry" -eq 1 ]; then echo "mode: dry run, simulated transport"; else echo "mode: real hardware"; fi
  echo "date (UTC): $(date -u +%Y-%m-%d)"
  echo "reader version: $("$reader" --version 2>/dev/null)"
} > "$result_file"

say "AccessVocaster hardware test. $total steps."
say "This script only starts the reader and reads its lines. It never changes a setting on the Vocaster."
say "It is safe to stop at any time: press Control and C. The result so far is kept."
say "At each step: do what it says, press Return, read the text, then answer y, n or s."
if [ "$dry" -eq 1 ]; then say "DRY RUN: simulated device, no hardware is touched, prompts answer themselves."; fi
say ""

# --- Steps -----------------------------------------------------------------

begin 1 "Get ready"
say "Close Vocaster Hub and any audio program that uses the Vocaster. Plug in the Vocaster."
say "Expected: nothing to see yet. Press Return when ready."
wait_return
printf 'step 1: get ready: done\n' >> "$result_file"
say ""

begin 2 "Start the reader"
say "The script starts the reader now. Expected text: connected, and the firmware number."
say "Press Return to start."
wait_return
start_reader
watch_for 6
fw=$(firmware_seen)
if [ -n "$fw" ]; then printf 'firmware seen: %s\n' "$fw" >> "$result_file"; fi
record 2 "reader connects"

begin 3 "Microphone 1 mute"
say "Press the mute button on microphone 1, wait a moment, then press it again."
say "Expected: Mic 1 muted within a second of the first press, then Mic 1 live after the second."
say "Press Return, then press the button twice. The script watches for 12 seconds."
wait_return
watch_for 12
record 3 "mic 1 mute"

begin 4 "Microphone 2 mute"
say "Do the same for microphone 2. Expected: Mic 2 muted, then Mic 2 live."
say "Press Return, then press the button twice. The script watches for 12 seconds."
wait_return
watch_for 12
record 4 "mic 2 mute"

begin 5 "Microphone 1 gain"
say "Turn the gain on microphone 1 up a few steps, then down a few steps."
say "Expected: the gain number for Mic 1 changes with each step and settles on the last value."
say "Press Return, then turn the gain. The script watches for 15 seconds."
wait_return
watch_for 15
record 5 "mic 1 gain"

begin 6 "Microphone 2 gain"
say "Do the same for microphone 2. Expected: the gain number for Mic 2 changes and settles."
say "Press Return, then turn the gain. The script watches for 15 seconds."
wait_return
watch_for 15
record 6 "mic 2 gain"

begin 7 "Selection, Enhance and Auto Gain"
say "Change the front panel selection, then Enhance, then start Auto Gain, if your unit has them."
say "Expected: Selection changes between host and guest, Enhance changes, Auto Gain active changes."
say "If your unit lacks one, type s at the question. Press Return, then make the changes."
say "The script watches for 25 seconds."
wait_return
watch_for 25
record 7 "selection, Enhance, Auto Gain"

begin 8 "Unplug and replug"
say "Unplug the USB cable from the Vocaster and wait five seconds."
say "Expected: disconnected, state unknown. Press Return, then unplug. The script watches for 8 seconds."
wait_return
watch_for 8
say "Now plug the cable back in. Expected: connected within five seconds."
say "Press Return, then plug in. The script watches for 8 seconds."
wait_return
watch_for 8
record 8 "unplug and replug"

begin 9 "Vocaster Hub open"
say "Open Vocaster Hub. Expected: the reader says busy, in plain words."
say "Press Return, then open Hub. The script watches for 15 seconds."
wait_return
watch_for 15
say "Now quit Vocaster Hub. Expected: connected again within ten seconds."
say "Press Return, then quit Hub. The script watches for 15 seconds."
wait_return
watch_for 15
record 9 "Hub busy and recovery"

begin 10 "Audio while the reader opens and closes 100 times"
say "Start playing music through the Vocaster and recording from it."
say "Expected: no dropout, click or gap heard in the music or in the recording."
say "Press Return to run 100 open and close cycles. Each one starts the reader, waits for connected, then stops it with SIGINT, and SIGTERM after 1 second if needed. There is a 2 second pause before each start."
wait_return
stop_reader
cycles=100
if [ "$dry" -eq 1 ]; then cycles=3; fi
ok=0
n=0
fault_counts=""
while [ "$n" -lt "$cycles" ]; do
  n=$((n + 1))
  # Fixed pause after the previous stop, so the device is not hit while it is
  # still settling.
  if [ "$dry" -eq 0 ]; then sleep 2; fi
  start_reader
  w=0
  while [ "$w" -lt 50 ]; do
    if grep -q '"kind":"snapshot"' "$out"; then ok=$((ok + 1)); break; fi
    sleep 0.1
    w=$((w + 1))
    if [ "$dry" -eq 1 ]; then break; fi
  done
  if ! grep -q '"kind":"snapshot"' "$out"; then
    # No snapshot: keep the last fault code from the reader's output, or none.
    code=$(grep -o '"kind":"fault","code":"[a-z_]*"' "$out" | tail -n 1 | sed 's/.*"code":"//; s/"$//')
    fault_counts="$fault_counts ${code:-none}"
  fi
  stop_reader
  if [ $((n % 10)) -eq 0 ]; then say "  $n cycles done, $ok connected."; fi
done
say "  Finished: $ok of $cycles cycles reached connected."
say "  Each cycle waited 2 seconds after the previous stop before starting."
if [ -n "$fault_counts" ]; then
  say "  Cycles with no snapshot, by last fault code:"
  for c in $(printf '%s\n' "$fault_counts" | tr ' ' '\n' | sed '/^$/d' | sort | uniq -c | awk '{print $2 "=" $1}'); do
    say "    $c"
    printf 'cycle fault %s\n' "$c" >> "$result_file"
  done
else
  say "  Every cycle reached a snapshot."
fi
printf 'cycles connected: %s of %s\n' "$ok" "$cycles" >> "$result_file"
say "Stop the music and listen to the recording."
record 10 "audio coexistence over $cycles cycles" "Was the music and the recording free of any dropout, click or gap?"

begin 11 "Kill the reader"
say "The script starts the reader, then stops it hard, then starts a new one. The app itself stops the reader gently (SIGTERM, then SIGKILL after 1.5 seconds)."
say "Expected: Reader restarted, once, within four seconds, and connected again."
say "The words Reader restarted come from this script, not from the app."
say "Press Return to run it."
wait_return
start_reader
if [ "$dry" -eq 1 ]; then sleep 0; else sleep 2; fi
before=$(date +%s)
if [ -n "${reader_pid:-}" ]; then kill -9 "$reader_pid" 2>/dev/null; wait "$reader_pid" 2>/dev/null; reader_pid=""; fi
say "  reader stopped"
start_reader
after=$(date +%s)
say "  Reader restarted (once), $((after - before)) seconds after the stop."
watch_for 4
record 11 "kill and restart"

begin 12 "Finish"
stop_reader
say "The result file is: $result_file"
say "It holds step results only. Check it holds no serial number or device name before sharing."
if [ "$dry" -eq 1 ]; then
  if grep -q -i -e 'serial' -e 'bluetooth' -e '[0-9a-f]\{2\}:[0-9a-f]\{2\}:[0-9a-f]\{2\}' "$result_file"; then
    say "DRY RUN CHECK FAILED: the result file holds something that looks like an identifier."
    exit 1
  fi
  say "Dry run complete. The result file held no identifier."
fi
exit 0
