#!/usr/bin/env bash
# test-check-swift-audio-rules.sh: proves scripts/check-swift-audio-rules.sh
# fails when a forbidden call is added, and when the search itself cannot run.
# Usage: bash scripts/test-check-swift-audio-rules.sh   (from the repository root)

set -u
script="$(cd "$(dirname "$0")" && pwd)/check-swift-audio-rules.sh"
work=$(mktemp -d) || exit 1
trap 'chmod -R u+rwx "$work" 2>/dev/null; rm -rf "$work"' EXIT
failures=0

expect() { # expect <exit code wanted> <name> <dir>
  local want="$1" name="$2" dir="$3" got
  bash "$script" "$dir" >"$work/out.txt" 2>&1
  got=$?
  if { [ "$want" = "0" ] && [ "$got" -eq 0 ]; } || { [ "$want" != "0" ] && [ "$got" -ne 0 ]; }; then
    echo "PASS: $name"
  else
    echo "FAIL: $name (exit $got, wanted $want)"
    sed 's/^/    /' "$work/out.txt"
    failures=1
  fi
}

mk() { mkdir -p "$1/macos/Sources"; printf 'import Foundation\n' > "$1/macos/Sources/A.swift"; }

mk "$work/clean"
expect 0 "a clean tree passes" "$work/clean"

for bad in 'synth.speak(utterance)' 'NSSpeechSynthesizer()' 'NSSound.beep()' 'NSBeep()' 'AudioServicesPlaySystemSound(1)' \
           'AVAudioPlayer(contentsOf: u)' 'kAudioHardwarePropertyDefaultOutputDevice' 'let e = AVAudioEngine()' 'run("/usr/bin/say")' \
           'run("/usr/bin/env", ["say"])' 'let p = "/bin/say"' 'AudioServicesCreateSystemSoundID(u, &i)' \
           'let p = Process()' 'let t = NSTask()' 'AVPlayer(url: u)' 'speak (utterance)' \
           'CGEvent.tapCreate(tap: .cghidEventTap)' 'let t = CGEventTap' 'NSEvent.addGlobalMonitorForEvents(matching: m)' 'AXIsProcessTrusted()' \
           'SMLoginItemSetEnabled(id, true)' 'let p = "~/Library/LaunchAgents/x.plist"' 'SMAppService.agent(plistName: p)'; do
  mk "$work/bad"
  printf '%s\n' "$bad" > "$work/bad/macos/Sources/B.swift"
  expect 1 "fails on: $bad" "$work/bad"
  rm -rf "$work/bad"
done

mk "$work/allowed"
printf 'let e = AVAudioEngine()\n' > "$work/allowed/macos/Sources/EngineSink.swift"
printf 'let p = "/usr/bin/say"; let a = ["-o", "x"]\n' > "$work/allowed/macos/Sources/SpeechRenderers.swift"
expect 0 "the engine in EngineSink and say with -o in SpeechRenderers pass" "$work/allowed"

mk "$work/saynoo"
printf 'let p = "/usr/bin/say"\n' > "$work/saynoo/macos/Sources/SpeechRenderers.swift"
expect 1 "say without -o fails" "$work/saynoo"

mk "$work/process"
printf 'let p = Process()\nlet s = "/usr/bin/say"; let a = ["-o"]\n' > "$work/process/macos/Sources/SpeechRenderers.swift"
expect 0 "Process and say with -o in SpeechRenderers pass" "$work/process"

mkdir -p "$work/empty"
expect 1 "a missing source folder fails" "$work/empty"

mk "$work/unreadable"
chmod 000 "$work/unreadable/macos/Sources/A.swift"
if [ "$(id -u)" != "0" ]; then expect 1 "an unreadable file is a failure, not a pass" "$work/unreadable"; fi

# The audio file check (check-no-audio-files.sh).
audio="$(cd "$(dirname "$0")" && pwd)/check-no-audio-files.sh"
mkdir -p "$work/files/Contents/MacOS"
printf 'x' > "$work/files/Contents/MacOS/AccessVocaster"
if bash "$audio" "$work/files" >/dev/null 2>&1; then echo "PASS: a bundle with no audio passes"; else echo "FAIL: a bundle with no audio failed"; failures=1; fi
printf 'x' > "$work/files/Contents/hello.AIFF"
if bash "$audio" "$work/files" >/dev/null 2>&1; then echo "FAIL: an audio file was not caught"; failures=1; else echo "PASS: an audio file is caught"; fi
mkdir -p "$work/nested/pkg/build" "$work/nested/pkg/target" "$work/nested/build"
printf 'x' > "$work/nested/build/top.wav"
if bash "$audio" "$work/nested" >/dev/null 2>&1; then echo "PASS: the top-level build folder is skipped"; else echo "FAIL: the top-level build folder was searched"; failures=1; fi
if bash "$audio" "$work/nested/" >/dev/null 2>&1; then echo "PASS: a trailing slash makes no difference"; else echo "FAIL: a trailing slash changed the result"; failures=1; fi
printf 'x' > "$work/nested/pkg/build/hidden.mp3"
if bash "$audio" "$work/nested" >/dev/null 2>&1; then echo "FAIL: audio in a nested build folder was missed"; failures=1; else echo "PASS: audio in a nested build folder is caught"; fi
rm "$work/nested/pkg/build/hidden.mp3"; printf 'x' > "$work/nested/pkg/target/hidden.ogg"
if bash "$audio" "$work/nested" >/dev/null 2>&1; then echo "FAIL: audio in a nested target folder was missed"; failures=1; else echo "PASS: audio in a nested target folder is caught"; fi
if bash "$audio" "$work/does-not-exist" >/dev/null 2>&1; then echo "FAIL: a missing folder passed"; failures=1; else echo "PASS: a missing folder fails"; fi

exit "$failures"
