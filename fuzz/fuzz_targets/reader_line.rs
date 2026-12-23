//! Fuzz the reader-line parser: untrusted bytes from the reader process.
//! It must never panic, and an accepted snapshot must hold only validated
//! fields.

#![no_main]

use accessvocaster_core::{ReaderMessage, parse_reader_line};
use libfuzzer_sys::fuzz_target;
use vocaster_protocol::Field;

fuzz_target!(|data: &[u8]| {
    if let Ok(ReaderMessage::Snapshot { snapshot, .. }) = parse_reader_line(data) {
        for m in snapshot.mics {
            if let Field::Known(db) = m.gain_db {
                assert!(db <= 70);
            }
        }
        if let Field::Known(v) = snapshot.bluetooth_volume {
            assert!(v <= 30);
        }
    }
});
