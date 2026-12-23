//! Transport rules, checked against the recording simulated transport.

use std::time::Duration;
use vocaster_protocol::{ProtocolError, RegisterId};
use vocaster_transport::sim::{Action, Call, SimHandle};
use vocaster_transport::{
    Device, InterfaceInfo, MAX_TRANSFER_TIMEOUT, Refusal, SimTransport, TransportError,
    check_transfer,
};

fn rig() -> (Device<SimTransport>, SimHandle) {
    let t = SimTransport::new();
    let h = t.handle();
    h.plug();
    (Device::new(t), h)
}

fn commands(h: &SimHandle) -> Vec<u32> {
    h.calls()
        .iter()
        .filter_map(|c| match c {
            Call::ControlOut {
                command: Some(c), ..
            } => Some(*c),
            _ => None,
        })
        .collect()
}

#[test]
fn a_device_off_the_table_is_refused_and_released() {
    let (mut d, h) = rig();
    h.set_identity(0x1235, 0x8218);
    assert_eq!(
        d.open().unwrap_err(),
        TransportError::Refused(Refusal::NotSupportedDevice)
    );
    assert!(!h.is_open());
    assert!(commands(&h).is_empty(), "nothing was sent to a stranger");
}

#[test]
fn only_interface_three_with_vendor_class_and_interrupt_in_is_accepted() {
    for bad in [
        InterfaceInfo {
            number: 2,
            class: 255,
            has_interrupt_in: true,
        },
        InterfaceInfo {
            number: 0,
            class: 1,
            has_interrupt_in: true,
        },
        InterfaceInfo {
            number: 3,
            class: 1,
            has_interrupt_in: true,
        },
        InterfaceInfo {
            number: 3,
            class: 255,
            has_interrupt_in: false,
        },
    ] {
        let (mut d, h) = rig();
        h.set_interface(bad);
        assert_eq!(
            d.open().unwrap_err(),
            TransportError::Refused(Refusal::WrongInterface)
        );
        assert!(!h.is_open());
        assert!(commands(&h).is_empty());
    }
}

#[test]
fn forbidden_commands_and_directions_never_pass_the_gate() {
    let t = Duration::from_millis(100);
    for (ty, req) in [
        (0xA1, 2),
        (0x21, 3),
        (0x21, 0),
        (0x21, 1),
        (0x00, 9),
        (0x00, 0),
        (0xA1, 9),
    ] {
        assert_eq!(
            check_transfer(ty, req, t),
            Err(TransportError::Refused(Refusal::ForbiddenTransfer)),
            "{ty:#x} {req}"
        );
    }
    for (ty, req) in [(0x21, 2), (0xA1, 3), (0xA1, 0)] {
        assert_eq!(check_transfer(ty, req, t), Ok(()));
    }
}

#[test]
fn every_timeout_is_at_most_one_second() {
    assert_eq!(MAX_TRANSFER_TIMEOUT, Duration::from_secs(1));
    assert_eq!(
        check_transfer(0x21, 2, Duration::from_millis(1001)),
        Err(TransportError::Refused(Refusal::BadTimeout))
    );
    assert_eq!(
        check_transfer(0x21, 2, Duration::ZERO),
        Err(TransportError::Refused(Refusal::BadTimeout))
    );
    let (mut d, h) = rig();
    d.open().unwrap();
    d.read_register(RegisterId::Panel).unwrap();
    assert_eq!(
        d.wait_notification(Duration::from_secs(2)),
        Err(TransportError::Refused(Refusal::BadTimeout))
    );
    for c in h.calls() {
        match c {
            Call::ControlIn { timeout_ms, .. } | Call::Wait { timeout_ms } => {
                assert!(timeout_ms <= 1000, "{c:?}");
            }
            _ => {}
        }
    }
}

#[test]
fn a_whole_session_uses_only_the_known_transfers_and_interface_three() {
    let (mut d, h) = rig();
    d.open().unwrap();
    for r in RegisterId::ALL {
        let data = d.read_register(r).unwrap();
        assert_eq!(data.len(), usize::from(r.length()));
    }
    d.close();
    let mut opens = 0;
    for c in h.calls() {
        match c {
            Call::ControlOut {
                request_type,
                request,
                ..
            } => {
                assert_eq!((request_type, request), (0x21, 2));
            }
            Call::ControlIn {
                request_type,
                request,
                ..
            } => {
                assert!(matches!((request_type, request), (0xA1, 3) | (0xA1, 0)));
            }
            Call::Open => opens += 1,
            Call::Close | Call::Wait { .. } => {}
        }
    }
    assert_eq!(opens, 1);
    // Three session-start-era commands plus three reads.
    assert_eq!(
        commands(&h),
        vec![0, 2, 0x0080_0000, 0x0080_0000, 0x0080_0000]
    );
}

#[test]
fn each_session_start_command_is_sent_once_even_when_it_fails() {
    let (mut d, h) = rig();
    h.apply(Action::ErrorField(true));
    assert!(matches!(
        d.open().unwrap_err(),
        TransportError::InvalidReply(ProtocolError::DeviceError { .. })
    ));
    assert_eq!(commands(&h), vec![0], "no retry of the first command");
    assert!(!h.is_open());
}

#[test]
fn a_session_start_reopen_sends_each_command_once_per_open() {
    let (mut d, h) = rig();
    d.open().unwrap();
    d.open().unwrap();
    assert_eq!(commands(&h), vec![0, 2, 0, 2]);
    assert_eq!(h.max_open(), 1, "the first handle was released first");
}

#[test]
fn bad_replies_are_refused() {
    for (action, check) in [
        (Action::ErrorField(true), "error"),
        (Action::Garbage(true), "garbage"),
        (Action::Overlong(true), "overlong"),
    ] {
        let (mut d, h) = rig();
        d.open().unwrap();
        h.apply(action);
        let e = d.read_register(RegisterId::Inputs).unwrap_err();
        assert!(
            matches!(e, TransportError::InvalidReply(_)),
            "{check}: {e:?}"
        );
    }
}

#[test]
fn an_overlong_reply_names_the_length_mismatch() {
    let (mut d, h) = rig();
    d.open().unwrap();
    h.apply(Action::Overlong(true));
    assert!(matches!(
        d.read_register(RegisterId::Bluetooth),
        Err(TransportError::InvalidReply(
            ProtocolError::LengthMismatch { .. }
        ))
    ));
}

#[test]
fn a_busy_claim_is_typed_and_never_forced() {
    let (mut d, h) = rig();
    h.apply(Action::Busy(true));
    assert_eq!(d.open().unwrap_err(), TransportError::Busy);
    assert_eq!(h.opens(), 0);
    assert!(commands(&h).is_empty());
}

#[test]
fn a_stalled_transfer_times_out_and_close_releases() {
    let (mut d, h) = rig();
    d.open().unwrap();
    h.apply(Action::Stall(true));
    assert_eq!(
        d.read_register(RegisterId::Panel).unwrap_err(),
        TransportError::Timeout
    );
    d.close();
    assert!(!h.is_open());
    assert_eq!(h.opens(), h.closes());
}

#[test]
fn untested_firmware_changes_no_rule() {
    let (mut d, h) = rig();
    h.apply(Action::Firmware(1770));
    let id = d.open().unwrap();
    assert!(!id.is_tested());
    assert_eq!(id.as_str(), "1770");
    d.read_register(RegisterId::Inputs).unwrap();
    // Same gate, same timeouts, same commands as tested firmware.
    assert_eq!(commands(&h), vec![0, 2, 0x0080_0000]);
    assert_eq!(
        check_transfer(0x21, 3, Duration::from_millis(100)),
        Err(TransportError::Refused(Refusal::ForbiddenTransfer))
    );
    assert!(h.calls().iter().all(|c| match c {
        Call::ControlIn { timeout_ms, .. } | Call::Wait { timeout_ms } => *timeout_ms <= 1000,
        _ => true,
    }));
    // A different vendor on an untested firmware is still refused.
    let (mut d2, h2) = rig();
    h2.apply(Action::Firmware(1770));
    h2.set_identity(0x1235, 0x0001);
    assert!(d2.open().is_err());
}

#[test]
fn not_open_means_no_transfer() {
    let (mut d, h) = rig();
    assert_eq!(
        d.read_register(RegisterId::Inputs).unwrap_err(),
        TransportError::NotOpen
    );
    assert!(h.calls().is_empty());
}

#[test]
fn the_real_transport_source_has_no_forbidden_call() {
    // A source check: no reset, configuration change, alternate setting or
    // driver detach anywhere in the libusb transport, and one claim only.
    let src = std::fs::read_to_string(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/src/rusb_transport.rs"
    ))
    .unwrap();
    for banned in [
        ".reset(",
        "set_active_configuration",
        "set_alternate_setting",
        "detach_kernel_driver",
        "attach_kernel_driver",
        "set_auto_detach_kernel_driver",
        "clear_halt",
        "write_interrupt",
        "write_bulk",
        "read_bulk",
        "vendored",
    ] {
        assert!(!src.contains(banned), "found {banned}");
    }
    assert_eq!(src.matches("claim_interface(").count(), 1);
    assert!(src.contains("claim_interface(CONTROL_INTERFACE)"));
}
