//! Golden frames from `fixtures/frames/`: simulated bytes, no device data.

use vocaster_protocol::{
    Field, FirmwareId, Mic, ProtocolError, RegisterId, RegisterReads, Request, Snapshot,
    validate_reply,
};

fn hex(text: &str) -> Vec<u8> {
    text.lines()
        .map(|l| l.split('#').next().unwrap_or(""))
        .flat_map(str::split_whitespace)
        .map(|b| u8::from_str_radix(b, 16).expect("hex byte"))
        .collect()
}

fn payload(register: RegisterId, frame: &str) -> Result<Vec<u8>, ProtocolError> {
    let req = Request::read_register(1, register);
    validate_reply(&req, &hex(frame)).map(<[u8]>::to_vec)
}

#[test]
fn golden_frames_validate_and_parse() {
    let inputs = payload(
        RegisterId::Inputs,
        include_str!("../../../fixtures/frames/inputs_ok.hex"),
    )
    .unwrap();
    let panel = payload(
        RegisterId::Panel,
        include_str!("../../../fixtures/frames/panel_ok.hex"),
    )
    .unwrap();
    let bt = payload(
        RegisterId::Bluetooth,
        include_str!("../../../fixtures/frames/bluetooth_ok.hex"),
    )
    .unwrap();
    let reads = RegisterReads {
        inputs: Some(&inputs),
        panel: Some(&panel),
        bluetooth: Some(&bt),
    };
    let s = Snapshot::parse(&FirmwareId::parse(b"1769").unwrap(), &reads);
    assert_eq!(s.mics[0].mute, Field::Known(true));
    assert_eq!(s.mics[1].mute, Field::Known(false));
    assert_eq!(s.mics[0].enhance, Field::Known(true));
    assert_eq!(s.mics[0].gain_db, Field::Known(58));
    assert_eq!(s.mics[1].gain_db, Field::Known(27));
    assert_eq!(s.selection, Field::Known(Mic::Guest));
    assert_eq!(s.bluetooth_power, Field::Known(true));
    assert_eq!(s.bluetooth_volume, Field::Known(12));
}

#[test]
fn bad_frames_are_refused() {
    assert_eq!(
        payload(
            RegisterId::Inputs,
            include_str!("../../../fixtures/frames/inputs_error_code.hex")
        ),
        Err(ProtocolError::DeviceError { code: 5 })
    );
    assert!(matches!(
        payload(
            RegisterId::Inputs,
            include_str!("../../../fixtures/frames/inputs_truncated.hex")
        ),
        Err(ProtocolError::LengthMismatch { .. })
    ));
}

#[test]
fn out_of_range_values_parse_as_unknown() {
    let panel = payload(
        RegisterId::Panel,
        include_str!("../../../fixtures/frames/panel_out_of_range.hex"),
    )
    .unwrap();
    let reads = RegisterReads {
        panel: Some(&panel),
        ..RegisterReads::default()
    };
    let s = Snapshot::parse(&FirmwareId::parse(b"1769").unwrap(), &reads);
    assert_eq!(s.mics[0].gain_db, Field::Unknown);
    assert_eq!(s.mics[1].gain_db, Field::Known(27));
    assert_eq!(s.selection, Field::Unknown);
}
