//! Capability lookup: arbitrary firmware identity text and register data.
//! Must never panic, and untested firmware must yield only confirmed fields.

#![no_main]

use libfuzzer_sys::fuzz_target;
use vocaster_protocol::{Field, FirmwareId, RegisterReads, Snapshot};

fuzz_target!(|data: &[u8]| {
    // First byte splits the input: identity text, then register data.
    let Some((&split, rest)) = data.split_first() else {
        return;
    };
    let split = usize::from(split).min(rest.len());
    let (id_bytes, reg_bytes) = rest.split_at(split);
    let Ok(fw) = FirmwareId::parse(id_bytes) else {
        return;
    };
    let reads = RegisterReads {
        inputs: Some(reg_bytes),
        panel: Some(reg_bytes),
        bluetooth: Some(reg_bytes),
    };
    let s = Snapshot::parse(&fw, &reads);
    if !fw.is_tested() {
        // Guest mute, phantom and Bluetooth are not confirmed on hardware.
        assert_eq!(s.mics[1].mute, Field::Unknown);
        assert_eq!(s.mics[0].phantom, Field::Unknown);
        assert_eq!(s.bluetooth_power, Field::Unknown);
    }
});
