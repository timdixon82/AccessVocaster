# Golden frames

Hand-built reply frames for the protocol tests. They are simulated bytes
written from `docs/protocol-facts.md`. They hold no real identifier and no
data captured from a device. Each file is hex bytes, with `#` starting a
comment. Header: command (4), payload size (2), sequence (2), error (4),
padding (4), then the payload.
