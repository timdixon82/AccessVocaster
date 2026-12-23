#!/usr/bin/env bash
# check-rust-rules.sh: repository rules for the Rust crates (security-review.md
# section 11, items 4 and 6). Fails if:
#   - any file under crates/ or fuzz/ contains a Linux driver identifier
#     (clean-room rule): scarlett2_ or SCARLETT2 in any case, struct or enum
#     names from that driver, or its Linux file names such as mixer_scarlett2,
#   - a crate other than accessvocaster-ffi lacks #![forbid(unsafe_code)] in
#     its src/lib.rs or src/main.rs, or
#   - accessvocaster-core depends on anything other than vocaster-protocol
#     (no audio, no USB).
# docs/protocol-facts.md may still cite Linux files and lines; it is not scanned.
# Usage: bash scripts/check-rust-rules.sh   (run from the repository root)

set -u
status=0

# Case-insensitive, so scarlett2_, SCARLETT2_ and SCARLETT2 all match.
# Patterns: the driver prefix, its struct names, its mixer file name.
patterns=(-e 'scarlett2' -e 'struct scarlett' -e 'mixer_scarlett')
scan_dirs=()
for d in crates fuzz; do
  [ -d "$d" ] && scan_dirs+=("$d")
done

if [ "${#scan_dirs[@]}" -gt 0 ] \
  && grep -rniI --exclude-dir=target --exclude-dir=corpus --exclude-dir=artifacts \
       "${patterns[@]}" "${scan_dirs[@]}"; then
  echo "FAIL: Linux driver identifier found under crates/ or fuzz/ (clean-room rule)."
  status=1
else
  echo "PASS: no Linux driver identifiers under crates/ or fuzz/."
fi

for dir in crates/*/; do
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

if [ -d crates/accessvocaster-core ]; then
  if ! command -v cargo >/dev/null 2>&1; then
    echo "SKIP: cargo not found, core dependency check not run."
  else
    if ! tree=$(cargo tree -p accessvocaster-core -e normal --prefix none); then
      echo "FAIL: cargo tree failed, core dependency check could not run."
      status=1
      tree=""
      tree_failed=1
    fi
    deps=$(printf '%s\n' "$tree" | awk 'NF {print $1}' | sort -u \
      | grep -v -e '^accessvocaster-core$' -e '^vocaster-protocol$')
    if [ "${tree_failed:-0}" -eq 1 ]; then
      :
    elif [ -n "$deps" ]; then
      echo "FAIL: accessvocaster-core has dependencies beyond vocaster-protocol:"
      echo "$deps"
      status=1
    else
      echo "PASS: accessvocaster-core depends on vocaster-protocol only."
    fi
  fi
fi

exit "$status"
