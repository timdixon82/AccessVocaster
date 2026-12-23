//! Reply parser: arbitrary bytes as a reply to each register read, then
//! parsed into a snapshot. Must never panic.

#![no_main]

use libfuzzer_sys::fuzz_target;
use vocaster_protocol::{FirmwareId, RegisterId, RegisterReads, Request, Snapshot, validate_reply};

fuzz_target!(|data: &[u8]| {
    let mut payloads: [Option<Vec<u8>>; 3] = [None, None, None];
    for (slot, register) in payloads.iter_mut().zip(RegisterId::ALL) {
        let request = Request::read_register(1, register);
        if let Ok(p) = validate_reply(&request, data) {
            *slot = Some(p.to_vec());
        }
    }
    // Also treat the raw bytes as register data of any length.
    let reads = RegisterReads {
        inputs: payloads[0].as_deref().or(Some(data)),
        panel: payloads[1].as_deref().or(Some(data)),
        bluetooth: payloads[2].as_deref().or(Some(data)),
    };
    if let Ok(fw) = FirmwareId::parse(b"1769") {
        let _ = Snapshot::parse(&fw, &reads);
    }
});
