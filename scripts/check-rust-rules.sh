#!/usr/bin/env bash
# check-rust-rules.sh: repository rules for the Rust crates (security-review.md
# section 11, items 4 and 6). Fails if:
#   - any file under crates/ contains a Linux driver identifier (scarlett2_ or
#     SCARLETT2_, any case), or
#   - a crate other than accessvocaster-ffi lacks #![forbid(unsafe_code)] in
#     its src/lib.rs or src/main.rs.
# Usage: bash scripts/check-rust-rules.sh   (run from the repository root)

set -u
status=0

if [ -d crates ] && grep -rniI --exclude-dir=target -e 'scarlett2_' crates; then
  echo "FAIL: Linux driver identifier found under crates/ (clean-room rule)."
  status=1
else
  echo "PASS: no Linux driver identifiers under crates/."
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

exit "$status"
