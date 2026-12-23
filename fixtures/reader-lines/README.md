# Reader line fixtures

One reader line per file, with no line end. They are simulated lines written
from `docs/reader-protocol.md`. They hold no real identifier.

- `valid_*.json` must parse in the core and must be the exact bytes the reader
  writes for the matching message (the reader tests compare them).
- `invalid_*.json` must be refused by the core parser with no panic.

The core tests (`crates/accessvocaster-core/tests/reader_lines.rs`) and the
reader tests (`crates/vocaster-reader`) both read this folder.
