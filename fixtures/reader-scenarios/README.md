# Reader scenarios

Timelines for the simulated transport, replayed by the reader with a virtual
clock. No real USB, no real identifiers. One action per line:

    <milliseconds> <action>

Actions: `plug`, `unplug`, `busy=<1|0>`, `stall=<1|0>`, `garbage=<1|0>`,
`error_field=<1|0>`, `overlong=<1|0>`, `firmware=<number>`, `mute=<h>,<g>`,
`gain=<h>,<g>`, `enhance=<h>,<g>`, `selection=<host|guest>`, `notify=<bits>`,
and `<milliseconds> end` to stop the run. `#` starts a comment.

Each `<name>.scn` has a `<name>.expected` file: the exact standard output of
`accessvocaster-reader --scenario <name>.scn` (a build with the `sim`
feature). Run the reader tests with `ACCESSVOCASTER_BLESS=1` to rewrite the
expected files, then review the difference by hand.

These are separate from `fixtures/scenarios/`, which replay messages into the
core. The reader scenarios replay a simulated device into the reader.
