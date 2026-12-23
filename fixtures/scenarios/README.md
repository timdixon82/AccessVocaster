# Scenario timelines

Plain data timelines for replay in the core with a virtual clock. No real
USB, no audio, no real identifiers. One event per line:

    <milliseconds> <kind> [name=value ...]

Kinds: `snapshot`, `fault code=<not_found|busy|untested|invalid_reply|transfer_error|timeout>`,
`heartbeat`, `sleep`, `wake`, `output state=<lost|available>`.

Snapshot values: `fw=<text>`, `tested=<1|0>`, `mute=<h>,<g>` with 1, 0 or x for
unknown, `gain=<h>,<g>` with a number or x, `enhance`, `auto` and `phantom`
like mute, and `selection=<host|guest|x>`. Unlisted fields are unknown.

Each `<name>.scn` has a `<name>.expected` file listing what the front end
would be given: `<milliseconds> <tone> <text>`. The core ticks every 100 ms
between events. Set `ACCESSVOCASTER_BLESS=1` when running the tests to
rewrite the expected files, then review the difference by hand.
