#!/usr/bin/env bash
# check-no-audio-files.sh: no audio file is committed or shipped. Tones are
# made by code and speech is made on the user's own Mac at first run, so
# neither the repository nor the app bundle holds any (provenance, step 4
# brief 4.1 items 5 and 7). Fails if the folder holds a file with an audio
# extension, at any depth. Only the top-level .git, target and build folders
# (our own output) are skipped; a folder of any of those names deeper down is
# searched. A search that errors is a FAIL, never a PASS.
# Usage: bash scripts/check-no-audio-files.sh <folder>...

set -u
if [ "$#" -eq 0 ]; then echo "FAIL: no folder named."; exit 1; fi
status=0
for d in "$@"; do
  if [ ! -d "$d" ]; then echo "FAIL: $d is not a folder, so nothing was checked."; status=1; continue; fi
  dd="${d%/}"; [ -n "$dd" ] || dd=/
  out=$(find "$dd" \( -path "$dd/.git" -o -path "$dd/target" -o -path "$dd/build" \) -prune -o -type f \
    \( -iname '*.aiff' -o -iname '*.aif' -o -iname '*.caf' -o -iname '*.wav' -o -iname '*.mp3' -o -iname '*.m4a' \
       -o -iname '*.aac' -o -iname '*.flac' -o -iname '*.ogg' -o -iname '*.opus' -o -iname '*.pcm' -o -iname '*.mid' \) -print)
  rc=$?
  if [ "$rc" -ne 0 ]; then echo "FAIL: the search in $d failed (exit $rc)."; status=1
  elif [ -n "$out" ]; then echo "FAIL: audio files in $d:"; printf '%s\n' "$out" | head -5 | sed 's/^/    /'; status=1
  else echo "PASS: no audio files in $d"; fi
done
exit "$status"
