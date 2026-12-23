#!/usr/bin/env bash
# check-app-release.sh: proves the release app holds no test code and no
# Python (step 4 brief section 3.1, items 2 and 7). Fails if any file named
# on the command line contains:
#   - the test launcher marker or its type name (the test-launcher feature),
#   - the simulated transport or the scenario option of the test reader
#     (only checked in the reader, with --reader),
#   - a Python interpreter path or a Homebrew library path (not the toolchain source paths in panic text) baked in.
# Usage: bash scripts/check-app-release.sh <file>...       app binary, static library
#        bash scripts/check-app-release.sh --reader <file> reader binary
# A file that cannot be read is a FAIL, never a PASS.

set -u
status=0
reader=0
if [ "${1:-}" = "--reader" ]; then reader=1; shift; fi
if [ "$#" -eq 0 ]; then echo "FAIL: no file named."; exit 1; fi

for f in "$@"; do
  if [ ! -r "$f" ]; then echo "FAIL: cannot read $f"; status=1; continue; fi
  strings_out=$(strings -a "$f") || { echo "FAIL: strings failed on $f"; status=1; continue; }
  bad=0
  if [ "$reader" -eq 1 ]; then
    patterns=(-e 'SimTransport' -e '--scenario' -e 'scenario_unreadable')
  else
    patterns=(-e 'accessvocaster-test-launcher-is-compiled-in' -e 'TestLauncher' -e 'test_launcher' -e '/usr/bin/python' -e 'python3' -e '/opt/homebrew/lib' -e '/opt/homebrew/opt' -e '/opt/homebrew/Cellar/libusb' -e '/usr/local/lib' -e '/usr/local/opt' -e '/usr/local/Cellar')
  fi
  if printf '%s\n' "$strings_out" | grep -q "${patterns[@]}"; then
    echo "FAIL: $f holds test code or Python:"
    printf '%s\n' "$strings_out" | grep -m 5 "${patterns[@]}"
    bad=1
    status=1
  fi
  [ "$bad" -eq 0 ] && echo "PASS: $f"
done
exit "$status"
