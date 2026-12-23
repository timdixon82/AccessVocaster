#!/usr/bin/env bash
# check-reader-release.sh: build the release reader, stage it with libusb as a
# dynamic library, and check the result (step 3 brief, sections 9 and 12).
# macOS only. It never runs the reader against hardware: the only runs are
# --help and a bad-argument run, which exit before any USB call.
#
# Checks:
#   - libusb is linked dynamically: the binary has no defined libusb symbols,
#   - otool -L lists system libraries and @rpath, @loader_path or
#     @executable_path entries only, with no /opt/homebrew or /usr/local,
#   - the release has no simulated-transport code (no --scenario, no strings),
#   - the help text says "reads state and never changes a setting".
# Usage: bash scripts/check-reader-release.sh [staging-dir]
# The staging dir (default: target/reader-stage) gets Helpers/ and Frameworks/.

set -u
status=0
fail() { echo "FAIL: $1"; status=1; }
pass() { echo "PASS: $1"; }

if [ "$(uname -s)" != "Darwin" ]; then
  echo "SKIP: this check needs macOS (otool, install_name_tool)."
  exit 0
fi

stage="${1:-target/reader-stage}"
if ! cargo build --locked --release -p vocaster-reader --features rusb; then
  echo "FAIL: release build failed (is libusb installed? brew install libusb pkgconf)."
  exit 1
fi

rm -rf "$stage"
mkdir -p "$stage/Helpers" "$stage/Frameworks"
bin="$stage/Helpers/accessvocaster-reader"
cp target/release/accessvocaster-reader "$bin" || { echo "FAIL: cannot copy the binary."; exit 1; }

# The libusb the binary was linked against.
libref=$(otool -L "$bin" | awk '/libusb/ {print $1; exit}')
if [ -z "$libref" ]; then
  fail "the binary has no libusb dependency (static link?)."
  exit 1
fi
cp -L "$libref" "$stage/Frameworks/libusb-1.0.0.dylib" || { echo "FAIL: cannot copy libusb."; exit 1; }
chmod u+w "$stage/Frameworks/libusb-1.0.0.dylib"
install_name_tool -id "@rpath/libusb-1.0.0.dylib" "$stage/Frameworks/libusb-1.0.0.dylib" || exit 1
install_name_tool -change "$libref" "@rpath/libusb-1.0.0.dylib" "$bin" || exit 1
install_name_tool -add_rpath "@executable_path/../Frameworks" "$bin" || exit 1
# Editing a binary invalidates its signature; sign again ad hoc (Q29: unsigned for now).
codesign --force --sign - "$stage/Frameworks/libusb-1.0.0.dylib" || exit 1
codesign --force --sign - "$bin" || exit 1

check_links() {
  local file="$1" bad
  bad=$(otool -L "$file" | tail -n +2 | awk '{print $1}' \
    | grep -v -e '^/usr/lib/' -e '^/System/Library/' -e '^@rpath/' -e '^@loader_path/' -e '^@executable_path/')
  # grep exit 1 (nothing left over) is the pass case.
  if [ -n "$bad" ]; then
    fail "$file links outside the system and the bundle: $bad"
  elif otool -L "$file" | grep -q -e '/opt/homebrew' -e '/usr/local'; then
    fail "$file names a Homebrew or /usr/local path."
  else
    pass "$file links system libraries and @rpath entries only."
  fi
}
check_links "$bin"
check_links "$stage/Frameworks/libusb-1.0.0.dylib"

# libusb must be dynamic: imported by the binary, never defined in it.
if ! defined=$(nm -gU "$bin"); then
  fail "nm failed on the binary."
elif printf '%s\n' "$defined" | grep -q -i 'libusb'; then
  fail "libusb symbols are defined inside the binary (static link)."
else
  pass "no libusb symbols are defined in the binary."
fi
if nm -gu "$bin" | grep -q 'libusb_'; then
  pass "libusb symbols are imported from the dynamic library."
else
  fail "the binary imports no libusb symbols."
fi

# No simulated transport in the release.
if strings -a "$bin" | grep -q -e 'SimTransport' -e 'from_scenario' -e 'scenario_unreadable' -e 'vocaster_transport::sim'; then
  fail "the release holds simulated-transport code or strings."
else
  pass "the release holds no simulated-transport code or strings."
fi
"$bin" --scenario /nonexistent >/dev/null 2>&1
if [ $? -eq 2 ]; then
  pass "the release refuses --scenario."
else
  fail "the release accepted --scenario."
fi

help=$("$bin" --help)
if printf '%s\n' "$help" | grep -q 'reads state and never changes a setting'; then
  pass "help text says it reads state and never changes a setting."
else
  fail "help text lacks the wording."
fi

echo "Staged under $stage"
exit "$status"
