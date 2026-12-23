# Reader line protocol, version 1

This is a technical page for developers. It is the only contract between the reader program and the core. The Swift front end does not read it; the front end talks to the core API only.

Status: stable for version 1. Changing it needs Jacob's agreement.

## Rules

- The reader writes one JSON object per line to standard output. UTF-8, line feed at the end of each line, no other bytes.
- The reader writes only fixed fault codes to standard error. Nothing else.
- Every number is an unsigned integer. There are no floats, no negative numbers and no free text.
- A line is at most 4096 bytes without its line end. Longer lines are refused.
- Every object has exactly the keys listed here. An unknown key, a missing key or a repeated key refuses the whole line.
- Strings hold no escape sequences and no control characters.
- The core never trusts a flag from the reader. In particular there is no `tested` key: the core works out whether the firmware is tested from the firmware text. A line that carries `tested` is refused as an unknown key.
- The core validates every value again, with the same capability table the reader used. On firmware that is not on the tested list, the core drops any field that was not confirmed on hardware to `"unknown"`, whatever the reader said.
- Three refused lines in a row make the core restart the reader.

## Kinds

Every line has `v` (the number 1), `t` (monotonic milliseconds on the reader's clock; the core ignores it and uses its own clock) and `kind`.

### heartbeat

`{"v":1,"t":2000,"kind":"heartbeat"}`

Sent at least once a second while nothing else is sent. Three seconds without any line, or without a valid one, and the core restarts the reader.

### fault

`{"v":1,"t":300,"kind":"fault","code":"busy"}`

`code` is one of `not_found`, `busy`, `untested`, `invalid_reply`, `transfer_error`, `timeout`. The reader sends a fault once when it starts, not again until a different one. While busy or not found it sends heartbeats and retries quietly: busy waits 1 second, 2 seconds, then 5 seconds between tries.

### snapshot

`{"v":1,"t":1500,"kind":"snapshot","firmware":"1769","fields":{...}}`

`firmware` is the bounded firmware text: 1 to 32 bytes, no control characters. It is a version number, never a serial number.

The reader sends one full snapshot after opening the device, then a new one only when something changed.

`fields` has exactly these 15 keys. A value the reader could not validate is the string `"unknown"`, never absent and never a guess.

| Key | Value |
| --- | --- |
| `mute_host`, `mute_guest` | `true`, `false` or `"unknown"` |
| `gain_host`, `gain_guest` | integer 0 to 70, or `"unknown"` |
| `enhance_host`, `enhance_guest` | `true`, `false` or `"unknown"` |
| `auto_active_host`, `auto_active_guest` | `true`, `false` or `"unknown"` |
| `auto_result_host`, `auto_result_guest` | `true`, `false` or `"unknown"` |
| `phantom_host`, `phantom_guest` | `true`, `false` or `"unknown"` |
| `selection` | `"host"`, `"guest"` or `"unknown"` |
| `bt_power` | `true`, `false` or `"unknown"` |
| `bt_volume` | integer 0 to 30, or `"unknown"` |

Host is microphone input 0 and Guest is input 1, as in `docs/protocol-facts.md`.

## Fixtures

`fixtures/reader-lines/` holds golden lines. Files named `valid_*.json` must parse in the core and must be the exact bytes the reader writes for the matching message. Files named `invalid_*.json` must be refused. The core tests and the reader tests read the same folder.

`fixtures/reader-scenarios/` holds timelines for the simulated device and the expected reader output for each.

## Starting the reader

The core starts the reader by an absolute path inside the app bundle, with an empty environment and no PATH lookup. The path is never read from settings or the environment in a release build. The core owns the pipe: there is no socket, no named pipe and no shared file.
