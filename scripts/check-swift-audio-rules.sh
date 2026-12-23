#!/usr/bin/env bash
# check-swift-audio-rules.sh: keeps every sound on the chosen output
# (step 4 brief 4.1 item 3, security-review P2). These APIs play to the
# default output device, which may be the Vocaster that callers and
# recordings hear. If this script fails, a change has added a way to make
# sound that skips the output the user chose. Do not loosen the list: remove
# the call and play through the audio sink (macos/Sources/AudioSink.swift).
#
# Fails if any Swift file under macos/Sources contains:
#   - speak( (so AVSpeechSynthesizer.speak), NSSpeechSynthesizer, NSSound,
#     NSBeep, AudioServicesPlaySystemSound and the other AudioServices
#     calls, AVAudioPlayer, AVPlayer  (they play on the default output),
#   - DefaultOutputDevice or DefaultSystemOutputDevice (a lookup of the default),
#   - AVAudioEngine outside EngineSink.swift (one place sets the device),
#   - the say command (any path or the bare name) outside SpeechRenderers.swift,
#     or in that file without -o (say without -o speaks aloud),
#   - Process( or NSTask outside SpeechRenderers.swift (no other way to run say).
#   - APIs that need the Accessibility or Input Monitoring permission (event
#     taps, global event monitors, key hooks): hotkeys use RegisterEventHotKey only,
#   - a login item written by any route except SMAppService.mainApp.
# A search that errors is a FAIL, never a PASS.
# Usage: bash scripts/check-swift-audio-rules.sh [root]   (root defaults to the repository root)

set -u
root="${1:-.}"
cd "$root" || { echo "FAIL: cannot enter $root."; exit 1; }
dir=macos/Sources
status=0
[ -d "$dir" ] || { echo "FAIL: $dir not found, so nothing was checked."; exit 1; }

# scan <name> <extended regex> [file glob exclusion]
scan() {
  local name="$1" pattern="$2" skip="${3:-}" out rc
  out=$(grep -rnE --include='*.swift' "$pattern" "$dir")
  rc=$?
  case "$rc" in
    0)
      if [ -n "$skip" ]; then out=$(printf '%s\n' "$out" | grep -v "$skip"); fi
      if [ -n "$out" ]; then
        echo "FAIL: $name"
        printf '%s\n' "$out" | head -5 | sed 's/^/    /'
        status=1
      else
        echo "PASS: $name"
      fi ;;
    1) echo "PASS: $name" ;;
    *) echo "FAIL: the search for \"$name\" failed (grep exit $rc), so nothing was checked."; status=1 ;;
  esac
}

scan "no API that plays on the default output" '(^|[^A-Za-z0-9_])speak[[:space:]]*\(|NSSpeechSynthesizer|NSSound|NSBeep|AudioServicesPlay|AudioServicesCreateSystemSoundID|AVAudioPlayer\b|AVPlayer\b'
scan "no lookup of the default output device" 'DefaultOutputDevice|DefaultSystemOutputDevice'
scan "AVAudioEngine only in EngineSink.swift" '\bAVAudioEngine\b' '^macos/Sources/EngineSink.swift:'
# The say command by any path ("/usr/bin/say", "bin/say") or as a bare "say" word in quotes.
SAY='bin/say|["'"'"']say["'"'"']'
scan "say only in SpeechRenderers.swift" "$SAY" '^macos/Sources/SpeechRenderers.swift:'
scan "processes only started in SpeechRenderers.swift" '\bProcess[[:space:]]*\(|\bNSTask\b|posix_spawn' '^macos/Sources/SpeechRenderers.swift:'

scan "no API that needs the Accessibility or Input Monitoring permission" 'CGEventTap|CGEvent\.tapCreate|addGlobalMonitorForEvents|IOHIDManager|IOHIDRequestAccess|AXIsProcessTrusted|AXUIElement|CGRequestListenEventAccess'
scan "login item only through SMAppService.mainApp" 'SMLoginItemSetEnabled|LSSharedFileList|LaunchAgents|SMAppService\.(loginItem|agent|daemon)'

# In the one file that runs say, the output must go to a file.
f="$dir/SpeechRenderers.swift"
if [ -f "$f" ]; then
  if grep -qE "$SAY" "$f"; then
    if grep -q '"-o"' "$f"; then echo "PASS: say is run with -o (to a file)"; else echo "FAIL: say is run without -o in $f"; status=1; fi
  else
    echo "PASS: no say in $f"
  fi
fi
exit "$status"
