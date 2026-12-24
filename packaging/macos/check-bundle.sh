#!/bin/bash
# Checks the built Mac bundle. Every finding fails the run (exit 1).
#   bash packaging/macos/check-bundle.sh [app-bundle] [test-stage]
# Defaults: build/package/AccessVocaster.app and build/package-test.
# The nine checks (step 4 brief section 6.2):
#   0 tools        otool, strings, nm, codesign, plutil and pgrep exist (else fail)
#   1 linkage      otool -L lists system libraries, @rpath and the exact bundled libusb path only;
#                  neither the reader nor libusb references _pipe2
#   2 paths        no /opt/homebrew or /usr/local string in any file of the bundle
#   3 test code    no sim or test-launcher code in the release app and reader
#   4 networking   no networking framework or library is linked
#   5 deployment   macOS 13.0 in Info.plist and in every binary, and in the README
#   6 stray files  the bundle holds exactly the expected files
#   7 identifier   Info.plist matches the one constant in config.sh, and is neutral
#   8 signing      every nested item and the app are ad-hoc signed and verify; no hardened runtime
#   9 smoke        the release reader runs by itself with no device (version, then its
#                  first output line); the release app starts it and reports "not connected";
#                  no reader is left after quit; the sim test stage plays a scenario
set -u
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=config.sh
. "$here/config.sh"
root="$(cd "$here/../.." && pwd)"
app="${1:-$root/build/package/$APP_NAME.app}"
stage="${2:-$root/build/package-test}"
status=0
fail() { echo "FAIL: $1"; status=1; }
pass() { echo "PASS: $1"; }

for tool in otool strings nm codesign plutil pgrep; do
  command -v "$tool" >/dev/null 2>&1 || { echo "FAIL: required tool '$tool' is missing, so the checks cannot run."; exit 1; }
done
if [ ! -d "$app" ]; then echo "FAIL: no app bundle at $app"; exit 1; fi
app="$(cd "$app" && pwd)"
exe="$app/Contents/MacOS/$APP_NAME"
helper="$app/Contents/Helpers/accessvocaster-reader"
lib="$app/Contents/Frameworks/libusb-1.0.0.dylib"
plist="$app/Contents/Info.plist"
binaries=("$exe" "$helper" "$lib")

# 6 first, so later checks can rely on the files being there.
expected=$'Contents/Frameworks/libusb-1.0.0.dylib\nContents/Helpers/accessvocaster-reader\nContents/Info.plist\nContents/MacOS/'"$APP_NAME"$'\nContents/_CodeSignature/CodeResources'
found="$(cd "$app" && find . -mindepth 1 \( -type f -o -type l \) | sed 's|^\./||' | LC_ALL=C sort)"
if [ "$found" = "$(printf '%s\n' "$expected" | LC_ALL=C sort)" ]; then
  pass "6 the bundle holds exactly the expected files."
else
  fail "6 unexpected or missing files in the bundle. Found:"; printf '%s\n' "$found" | sed 's/^/    /'
fi
if find "$app" \( -iname '*.p12' -o -iname '*.p8' -o -iname '*.cer' -o -iname '.env*' -o -iname 'settings*' -o -iname 'inputs' -o -iname 'diagnostics' \) | grep -q .; then
  fail "6 a key, settings, .env, inputs or diagnostics file is in the bundle."
fi
if ! bash "$root/scripts/check-no-audio-files.sh" "$app" >/dev/null; then fail "6 an audio file is in the bundle."; fi
for b in "${binaries[@]}"; do [ -f "$b" ] || { fail "missing $b"; echo "Cannot go on."; exit 1; }; done

# 1 linkage
s1=0
deps_of() { otool -L "$1" | tail -n +2 | awk '{print $1}'; }
for b in "${binaries[@]}"; do
  deps="$(otool -L "$b")" || { fail "1 otool failed on ${b#"$app"/}."; s1=1; continue; }
  bad="$(printf '%s\n' "$deps" | tail -n +2 | awk '{print $1}' | grep -v -x -e '/usr/lib/.*' -e '/System/Library/.*' -e '@rpath/.*' -e '@loader_path/../Frameworks/libusb-1.0.0.dylib')"
  if [ -n "$bad" ]; then fail "1 ${b#"$app"/} links outside the system and the bundle: $bad"; s1=1; fi
done
# Every @rpath name must exist in Frameworks, so nothing is found by luck.
for b in "${binaries[@]}"; do
  for ref in $(deps_of "$b" | grep '^@rpath/'); do
    case "$(basename "$b")" in libusb-1.0.0.dylib) [ "$ref" = "@rpath/libusb-1.0.0.dylib" ] && continue ;; esac
    [ -f "$app/Contents/Frameworks/${ref#@rpath/}" ] || { fail "1 ${b#"$app"/} needs $ref, which is not in Frameworks."; s1=1; }
  done
done
if ! deps_of "$helper" | grep -q '@rpath/libusb-1.0.0.dylib'; then fail "1 the reader does not link the bundled libusb."; s1=1; fi
if ! otool -l "$helper" | grep -A2 LC_RPATH | grep -q '@loader_path/../Frameworks'; then fail "1 the reader lacks the rpath @loader_path/../Frameworks."; s1=1; fi
# libusb must not import pipe2, which the oldest supported macOS lacks.
for b in "$helper" "$lib"; do
  undef="$(nm -u "$b")" || { fail "1 nm failed on ${b#"$app"/}."; s1=1; continue; }
  if printf '%s\n' "$undef" | grep -E -q '(^|[[:space:]])_pipe2$'; then fail "1 ${b#"$app"/} references _pipe2."; s1=1; fi
done
[ "$s1" -eq 0 ] && pass "1 every binary links system libraries, @rpath and the bundled libusb only; no _pipe2."

# 2 no Homebrew or /usr/local string, in every file including the plist
s2=0
while IFS= read -r f; do
  strs="$(strings -a "$f")" || { fail "2 strings failed on ${f#"$app"/}."; s2=1; continue; }
  if printf '%s\n' "$strs" | grep -q -e '/opt/homebrew' -e '/usr/local'; then fail "2 ${f#"$app"/} holds a /opt/homebrew or /usr/local string."; s2=1; fi
done < <(find "$app" -type f)
[ "$s2" -eq 0 ] && pass "2 no /opt/homebrew or /usr/local string in the bundle."

# 3 no test code. Reuses the repository check: test launcher, Python, Homebrew paths, sim code.
if bash "$root/scripts/check-app-release.sh" "$exe" >/dev/null && bash "$root/scripts/check-app-release.sh" --reader "$helper" >/dev/null; then
  pass "3 the release app and reader hold no sim or test-launcher code."
else
  fail "3 the release app or reader holds test code."
fi

# 4 networking. The list is closed on purpose: add to it, never remove from it.
net='Network\.framework|CFNetwork|NetworkExtension|libnetwork|libcurl|libssl|libcrypto|SystemConfiguration|WebKit|GSS\.framework'
s4=0
for b in "${binaries[@]}"; do
  deps="$(otool -L "$b")" || { fail "4 otool failed on ${b#"$app"/}."; s4=1; continue; }
  if printf '%s\n' "$deps" | tail -n +2 | grep -E -q "$net"; then fail "4 ${b#"$app"/} links a networking library."; s4=1; fi
done
[ "$s4" -eq 0 ] && pass "4 no networking framework is linked."

# 5 deployment target
s5=0
[ "$(plutil -extract LSMinimumSystemVersion raw "$plist")" = "$MIN_MACOS" ] || { fail "5 LSMinimumSystemVersion is not $MIN_MACOS."; s5=1; }
for b in "${binaries[@]}"; do
  minos="$(otool -l "$b" | awk '/LC_BUILD_VERSION/ {f=1} f && /minos/ {print $2; exit}')"
  if [ "$minos" != "$MIN_MACOS" ]; then fail "5 ${b#"$app"/} has deployment target '$minos', not $MIN_MACOS."; s5=1; fi
done
grep -q "Minimum macOS version: $MIN_MACOS" "$root/README.md" || { fail "5 README.md does not state the minimum macOS version $MIN_MACOS."; s5=1; }
[ "$s5" -eq 0 ] && pass "5 the deployment target is macOS $MIN_MACOS everywhere."

# 7 identifier
id="$(plutil -extract CFBundleIdentifier raw "$plist")"
s7=0
[ "$id" = "$BUNDLE_ID" ] || { fail "7 Info.plist identifier '$id' is not the constant '$BUNDLE_ID'."; s7=1; }
printf '%s' "$id" | grep -E -q '^[a-z0-9-]+(\.[a-z0-9-]+){2,}$' || { fail "7 the identifier is not reverse-domain form."; s7=1; }
printf '%s' "$id" | grep -q -i 'dixon' && { fail "7 the identifier names a person."; s7=1; }
printf '%s' "$id" | grep -q -i 'accessvocaster' || { fail "7 the identifier is not tied to the project name."; s7=1; }
# The cache folder is named in Swift (SpeechService.swift) and in the in-app removal text
# (InfoWindows.swift). Both must name the same identifier as the constant.
for sw in SpeechService.swift InfoWindows.swift; do
  grep -F -q "$BUNDLE_ID" "$root/macos/Sources/$sw" || { fail "7 macos/Sources/$sw does not name $BUNDLE_ID (change it with config.sh)."; s7=1; }
done
[ "$s7" -eq 0 ] && pass "7 the identifier is $id, from the one constant."
[ "$id" = "org.accessvocaster.app" ] && echo "NOTE: the identifier is still the placeholder. Tim sets the final value before the first public release."

# 8 signing
s8=0
for item in "$lib" "$helper" "$app"; do
  if ! codesign --verify --strict "$item" 2>/dev/null; then fail "8 ${item#"$app"/} does not verify."; s8=1; continue; fi
  info="$(codesign -dvv "$item" 2>&1)"
  printf '%s\n' "$info" | grep -q 'Signature=adhoc' || { fail "8 ${item#"$app"/} is not ad-hoc signed."; s8=1; }
  printf '%s\n' "$info" | grep -q 'flags=.*runtime' && { fail "8 ${item#"$app"/} has the hardened runtime on (not decided yet, Q29)."; s8=1; }
done
[ "$s8" -eq 0 ] && pass "8 libusb, helper and app are ad-hoc signed and verify; hardened runtime is off."

# 9 smoke tests
s9=0
# 9a the release reader itself, with no device. dyld loads the bundled libusb
# at launch, so a clean --version run proves the library loaded. Then the reader
# is started with no arguments and must write its first JSON line.
ver="$("$helper" --version 2>&1)"; vrc=$?
if [ "$vrc" -eq 0 ] && printf '%s' "$ver" | grep -q '^accessvocaster-reader '; then
  pass "9 the release reader starts and loads the bundled libusb ($ver)."
else
  fail "9 the release reader did not run (exit $vrc): $ver"; s9=1
fi
rdir="$(mktemp -d "${TMPDIR:-/tmp}/av-reader.XXXXXX")"
"$helper" >"$rdir/out.txt" 2>"$rdir/err.txt" &
rpid=$!
got=0
for _ in $(seq 1 20); do
  if head -1 "$rdir/out.txt" 2>/dev/null | grep -q '^{'; then got=1; break; fi
  kill -0 "$rpid" 2>/dev/null || break
  sleep 0.5
done
if [ "$got" -eq 1 ]; then pass "9 the release reader with no device wrote its first status line."; else fail "9 the release reader wrote no status line. Error output:"; head -3 "$rdir/err.txt" | sed 's/^/    /'; s9=1; fi
kill -TERM "$rpid" 2>/dev/null
wait "$rpid" 2>/dev/null
rm -rf "$rdir"

# 9b the release app starts the reader, reports "not connected", and on quit leaves none.
home="$(mktemp -d "${TMPDIR:-/tmp}/av-smoke.XXXXXX")"
out="$home/status.txt"
HOME="$home" "$exe" --print-status >"$out" 2>"$home/stderr.txt" &
pid=$!
ok=0
seen=0
for _ in $(seq 1 40); do
  if pgrep -f "$helper" >/dev/null; then seen=1; fi
  if [ "$seen" -eq 1 ] && grep -q 'not connected' "$out" 2>/dev/null; then ok=1; break; fi
  kill -0 "$pid" 2>/dev/null || break
  sleep 0.5
done
if [ "$ok" -eq 1 ]; then pass "9 the release app started its reader and reports not connected."; else fail "9 the app did not start the reader and report not connected (reader seen: $seen). Output:"; head -5 "$out" | sed 's/^/    /'; s9=1; fi
kill -TERM "$pid" 2>/dev/null
wait "$pid" 2>/dev/null
left=1
for _ in $(seq 1 20); do
  if ! pgrep -f "$helper" >/dev/null; then left=0; break; fi
  sleep 0.5
done
if [ "$left" -eq 0 ]; then pass "9 no reader is left running after the app quits."; else fail "9 a reader is still running after the app quit."; pkill -f "$helper"; s9=1; fi
rm -rf "$home"

reader="$stage/Helpers/accessvocaster-reader"
if [ -x "$reader" ]; then
  lines="$("$reader" --scenario "$root/fixtures/reader-scenarios/connect.scn" 2>/dev/null)"
  rc=$?
  if [ "$rc" -eq 0 ] && printf '%s\n' "$lines" | head -1 | grep -q '^{'; then
    pass "9 the sim test reader plays a scenario through the bundled libusb."
  else
    fail "9 the sim test reader failed on the connect scenario (exit $rc)."; s9=1
  fi
else
  fail "9 the test stage is missing at $stage (run build-bundle.sh test)."; s9=1
fi
[ "$s9" -ne 0 ] && status=1
exit "$status"
