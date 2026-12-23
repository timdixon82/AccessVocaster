#!/usr/bin/env bash
# test-check-rust-rules.sh: proves scripts/check-rust-rules.sh fails when a
# check fails, and in particular that a search error is a FAIL, not a PASS.
# Usage: bash scripts/test-check-rust-rules.sh   (from the repository root)

set -u
script="$(cd "$(dirname "$0")" && pwd)/check-rust-rules.sh"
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

mk() { # mk <dir>: a clean tree with one crate
  mkdir -p "$1/crates/demo/src"
  printf '#![forbid(unsafe_code)]\n' > "$1/crates/demo/src/lib.rs"
}

mk "$work/clean"
expect 0 "a clean tree passes" "$work/clean"

mk "$work/ident"
printf '// a driver identifier: SCARLETT2_X\n' > "$work/ident/crates/demo/src/other.rs"
expect 1 "a driver identifier fails" "$work/ident"

mk "$work/nounsafe"
printf 'pub fn f() {}\n' > "$work/nounsafe/crates/demo/src/lib.rs"
expect 1 "a missing forbid(unsafe_code) fails" "$work/nounsafe"

mk "$work/unsafe_elsewhere"
printf '#![forbid(unsafe_code)]\nfn f() { unsafe { } }\n' > "$work/unsafe_elsewhere/crates/demo/src/lib.rs"
expect 1 "unsafe outside accessvocaster-ffi fails" "$work/unsafe_elsewhere"

mk "$work/ffi_ok"
mkdir -p "$work/ffi_ok/crates/accessvocaster-ffi/src"
printf '#![deny(unsafe_op_in_unsafe_fn)]\nfn f() { unsafe { } }\n' > "$work/ffi_ok/crates/accessvocaster-ffi/src/lib.rs"
expect 0 "unsafe inside accessvocaster-ffi passes" "$work/ffi_ok"

mk "$work/ffi_lax"
mkdir -p "$work/ffi_lax/crates/accessvocaster-ffi/src"
printf 'fn f() { unsafe { } }\n' > "$work/ffi_lax/crates/accessvocaster-ffi/src/lib.rs"
expect 1 "accessvocaster-ffi without deny(unsafe_op_in_unsafe_fn) fails" "$work/ffi_lax"

if [ "$(id -u)" -ne 0 ]; then
  mk "$work/unreadable"
  printf 'hello\n' > "$work/unreadable/crates/demo/src/secret.rs"
  chmod 000 "$work/unreadable/crates/demo/src/secret.rs"
  expect 1 "a search error (unreadable file) is a FAIL, not a PASS" "$work/unreadable"
else
  echo "SKIP: running as root, the unreadable-file check cannot run."
fi

mk "$work/drift"
echo 0.1.0 > "$work/drift/VERSION"
echo '{ ".": "0.1.0" }' > "$work/drift/.release-please-manifest.json"
printf '[workspace.package]\nversion = "0.1.0"\n' > "$work/drift/Cargo.toml"
mkdir -p "$work/drift/macos"
printf '<key>CFBundleVersion</key><string>0.2</string>\n<key>CFBundleShortVersionString</key><string>0.1.0</string>\n' > "$work/drift/macos/Info.plist"
printf 'Version: 0.1.0. Text.\n' > "$work/drift/README.md"
expect 1 "version drift fails" "$work/drift"
printf '<key>CFBundleVersion</key><string>0.1.0</string>\n<key>CFBundleShortVersionString</key><string>0.1.0</string>\n' > "$work/drift/macos/Info.plist"
expect 0 "aligned versions pass" "$work/drift"

exit "$failures"
