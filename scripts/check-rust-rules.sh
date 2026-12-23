#!/usr/bin/env bash
# check-rust-rules.sh: repository rules for the Rust crates (security-review.md
# section 11, items 4 and 6). Fails if:
#   - any file under crates/ or fuzz/ contains a Linux driver identifier
#     (clean-room rule): scarlett2_ or SCARLETT2 in any case, struct or enum
#     names from that driver, or its Linux file names such as mixer_scarlett2,
#   - a crate other than accessvocaster-ffi lacks #![forbid(unsafe_code)] in
#     its src/lib.rs or src/main.rs,
#   - the word unsafe appears in code outside crates/accessvocaster-ffi, or
#     accessvocaster-ffi lacks #![deny(unsafe_op_in_unsafe_fn)],
#   - accessvocaster-core depends on anything beyond vocaster-protocol (no
#     audio, no USB),
#   - the reader dependency tree holds a network crate, or the reader does
#     not use rusb in system-library mode (no vendored or static feature),
#   - the version in VERSION, .release-please-manifest.json, Cargo.toml,
#     macos/Info.plist and README.md differs.
# A tool that cannot run, or a search that errors, is a FAIL, never a PASS.
# docs/protocol-facts.md may still cite Linux files and lines; it is not scanned.
# Usage: bash scripts/check-rust-rules.sh [root]   (root defaults to the repository root)

set -u
root="${1:-.}"
cd "$root" || { echo "FAIL: cannot enter $root."; exit 1; }
status=0

# Case-insensitive, so scarlett2_, SCARLETT2_ and SCARLETT2 all match.
patterns=(-e 'scarlett2' -e 'struct scarlett' -e 'mixer_scarlett')
scan_dirs=()
for d in crates fuzz; do
  [ -d "$d" ] && scan_dirs+=("$d")
done

if [ "${#scan_dirs[@]}" -gt 0 ]; then
  grep -rniI --exclude-dir=target --exclude-dir=corpus --exclude-dir=artifacts \
    "${patterns[@]}" "${scan_dirs[@]}"
  rc=$?
  # grep: 0 = a match, 1 = no match, 2 or more = the search itself failed.
  case "$rc" in
    0) echo "FAIL: Linux driver identifier found under crates/ or fuzz/ (clean-room rule)."; status=1 ;;
    1) echo "PASS: no Linux driver identifiers under crates/ or fuzz/." ;;
    *) echo "FAIL: the identifier search failed (grep exit $rc), so nothing was checked."; status=1 ;;
  esac
else
  echo "PASS: no crates/ or fuzz/ directory to scan."
fi

for dir in crates/*/; do
  [ -d "$dir" ] || continue
  name=$(basename "$dir")
  [ "$name" = "accessvocaster-ffi" ] && continue
  found=0
  for f in "$dir"src/lib.rs "$dir"src/main.rs; do
    if [ -f "$f" ] && grep -q '^#!\[forbid(unsafe_code)\]' "$f"; then
      found=1
    fi
  done
  if [ "$found" -eq 1 ]; then
    echo "PASS: $name forbids unsafe code."
  else
    echo "FAIL: $name has no #![forbid(unsafe_code)] in src/lib.rs or src/main.rs."
    status=1
  fi
done

# The word unsafe (whole word, so unsafe_code does not count) may appear only
# in accessvocaster-ffi, in code. Lines that start with a comment are skipped.
if [ "${#scan_dirs[@]}" -gt 0 ]; then
  hits=$(grep -rnwI --include='*.rs' --exclude-dir=target unsafe "${scan_dirs[@]}")
  rc=$?
  case "$rc" in
    0|1)
      hits=$(printf '%s\n' "$hits" | grep -v -e '^crates/accessvocaster-ffi/' -e '^[^:]*:[0-9]*:[[:space:]]*//' -e '^$')
      if [ -n "$hits" ]; then
        echo "FAIL: unsafe appears outside accessvocaster-ffi:"
        echo "$hits"
        status=1
      else
        echo "PASS: unsafe appears only in accessvocaster-ffi."
      fi
      ;;
    *) echo "FAIL: the unsafe search failed (grep exit $rc)."; status=1 ;;
  esac
  if [ -f crates/accessvocaster-ffi/src/lib.rs ]; then
    if grep -q '^#!\[deny(unsafe_op_in_unsafe_fn)\]' crates/accessvocaster-ffi/src/lib.rs; then
      echo "PASS: accessvocaster-ffi denies unsafe_op_in_unsafe_fn."
    else
      echo "FAIL: accessvocaster-ffi lacks #![deny(unsafe_op_in_unsafe_fn)]."
      status=1
    fi
  fi
fi

# Direct and indirect crate names of a package, one per line, or a failure.
tree_names() {
  local out
  if ! out=$(cargo tree -p "$1" -e normal --prefix none "${@:2}"); then
    return 1
  fi
  printf '%s\n' "$out" | awk 'NF {print $1}' | sort -u
}

if [ -d crates/accessvocaster-core ] || [ -d crates/vocaster-reader ]; then
  if ! command -v cargo >/dev/null; then
    echo "FAIL: cargo not found, dependency checks could not run."
    status=1
  fi
fi

if [ -d crates/accessvocaster-core ] && command -v cargo >/dev/null; then
  if ! names=$(tree_names accessvocaster-core); then
    echo "FAIL: cargo tree failed, core dependency check could not run."
    status=1
  else
    deps=$(printf '%s\n' "$names" | grep -v -e '^accessvocaster-core$' -e '^vocaster-protocol$')
    if [ -n "$deps" ]; then
      echo "FAIL: accessvocaster-core has dependencies beyond vocaster-protocol:"
      echo "$deps"
      status=1
    else
      echo "PASS: accessvocaster-core depends on vocaster-protocol only."
    fi
  fi
fi

if [ -d crates/vocaster-reader ] && command -v cargo >/dev/null; then
  if ! names=$(tree_names vocaster-reader --features rusb); then
    echo "FAIL: cargo tree failed, reader dependency check could not run."
    status=1
  else
    net=$(printf '%s\n' "$names" | grep -x -e reqwest -e hyper -e hyper-util -e ureq -e isahc \
      -e surf -e curl -e curl-sys -e openssl -e openssl-sys -e native-tls -e rustls \
      -e tokio -e async-std -e mio -e socket2)
    # grep exit 1 means no network crate. Exit 2 would be a failed search.
    rc=$?
    if [ "$rc" -ge 2 ]; then
      echo "FAIL: the network crate search failed (grep exit $rc)."
      status=1
    elif [ -n "$net" ]; then
      echo "FAIL: the reader tree holds network crates:"
      echo "$net"
      status=1
    else
      echo "PASS: the reader tree holds no network crate."
    fi
    if printf '%s\n' "$names" | grep -q -x 'libusb1-sys'; then
      if cargo tree -p vocaster-reader --features rusb -e features --prefix none | grep -q -e 'rusb feature "vendored"' -e 'libusb1-sys feature "vendored"'; then
        echo "FAIL: rusb or libusb1-sys vendored feature is on."
        status=1
      else
        echo "PASS: rusb uses the system libusb (no vendored feature)."
      fi
    fi
  fi
fi

# Version alignment (Q30 B): five places, one number.
if [ -f VERSION ]; then
  v_file=$(tr -d '[:space:]' < VERSION)
  v_manifest=$(sed -n 's/.*"\.": *"\([^"]*\)".*/\1/p' .release-please-manifest.json)
  v_cargo=$(sed -n '/^\[workspace.package\]/,/^\[/{s/^version = "\(.*\)"/\1/p;}' Cargo.toml)
  v_plist_short=$(sed -n 's/.*CFBundleShortVersionString<\/key><string>\([^<]*\)<.*/\1/p' macos/Info.plist)
  v_plist_build=$(sed -n 's/.*CFBundleVersion<\/key><string>\([^<]*\)<.*/\1/p' macos/Info.plist)
  v_readme=$(sed -n 's/^Version: \([0-9][0-9.]*\)\..*/\1/p' README.md | head -n 1)
  if [ -n "$v_file" ] && [ "$v_file" = "$v_manifest" ] && [ "$v_file" = "$v_cargo" ] \
    && [ "$v_file" = "$v_plist_short" ] && [ "$v_file" = "$v_plist_build" ] && [ "$v_file" = "$v_readme" ]; then
    echo "PASS: version $v_file agrees in VERSION, manifest, Cargo.toml, Info.plist and README."
  else
    echo "FAIL: versions differ. VERSION=$v_file manifest=$v_manifest Cargo=$v_cargo plist=$v_plist_short/$v_plist_build README=$v_readme"
    status=1
  fi
fi

exit "$status"
