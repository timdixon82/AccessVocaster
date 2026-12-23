//! The seven Python feedback tests, ported one for one as the baseline.
//! Wording follows design.md section 7 ("live", not "unmuted"); reminder
//! settings use the new schema.

mod common;
use accessvocaster_core::{FaultCode, Settings, ToneId};
use common::*;
use vocaster_protocol::{Field, Mic};

#[test]
fn physical_host_events() {
    let mut r = Rig::new();
    r.send(snap([true, false], [58, 27]));
    assert_eq!(r.texts(), ["Vocaster connected. Host muted. Guest live."]);
    r.clock.set(1_000);
    r.send(snap([false, false], [58, 27]));
    let a = r.drain();
    assert_eq!(a.len(), 1);
    assert_eq!(a[0].tone, ToneId::Unmuted);
    r.clock.set(2_000);
    r.send(snap([true, false], [58, 27]));
    assert_eq!(r.drain()[0].tone, ToneId::Muted);
    r.clock.set(3_000);
    r.send(snap([true, false], [58, 27]));
    assert!(r.drain().is_empty());
}

#[test]
fn reminder_disconnect_and_reconnect() {
    let mut r = Rig::with_settings(reminder_settings(true, false, 15));
    r.send(snap([true, false], [58, 27]));
    r.drain();
    r.at(14_900);
    assert!(r.drain().is_empty());
    r.at(15_000);
    assert_eq!(r.drain()[0].tone, ToneId::Reminder);
    r.clock.set(16_000);
    r.fault(FaultCode::NotFound);
    assert!(r.texts()[0].contains("unknown"));
    r.at(40_000);
    assert!(r.drain().is_empty());
    r.clock.set(41_000);
    r.send(snap([false, false], [58, 27]));
    assert!(r.texts()[0].contains("Host live"));
    r.at(60_000);
    assert!(r.drain().is_empty());
}

#[test]
fn gain_announce_latest_only() {
    let mut r = Rig::new();
    r.send(snap([true, false], [58, 27]));
    r.drain();
    r.clock.set(1_000);
    r.send(snap([true, false], [59, 27]));
    r.clock.set(1_200);
    r.send(snap([true, false], [63, 27]));
    r.at(1_350);
    assert!(r.drain().is_empty());
    r.at(1_390);
    assert_eq!(r.texts(), ["Host gain 63 decibels."]);
}

#[test]
fn guest_and_processing() {
    let mut r = Rig::new();
    r.send(snap([true, false], [58, 27]));
    r.drain();
    r.clock.set(1_000);
    let mut s = snap([true, true], [58, 27]);
    s.mics[0].enhance = Field::Known(true);
    s.mics[1].phantom = Field::Known(true);
    s.mics[0].auto_gain_active = Field::Known(true);
    r.send(s);
    let mut got = r.texts();
    got.sort();
    assert_eq!(
        got,
        [
            "Guest 48 volt phantom power is on.",
            "Guest muted.",
            "Host Auto Gain started.",
            "Host Enhance is on."
        ]
    );
    r.clock.set(2_000);
    s.mics[0].auto_gain_active = Field::Known(false);
    r.send(s);
    assert_eq!(r.texts(), ["Host Auto Gain finished."]);
}

#[test]
fn panel_selection() {
    let mut r = Rig::new();
    r.send(snap([true, false], [58, 27]));
    r.drain();
    let mut s = snap([true, false], [58, 27]);
    s.selection = Field::Known(Mic::Guest);
    r.clock.set(1_000);
    r.send(s);
    assert_eq!(r.texts(), ["Guest selected."]);
    s.selection = Field::Unknown; // a value the facts page does not name
    r.clock.set(2_000);
    r.send(s);
    assert!(r.drain().is_empty());
}

#[test]
fn bluetooth_power_not_connection() {
    let mut r = Rig::new();
    let mut s = snap([true, false], [58, 27]);
    s.bluetooth_power = Field::Known(false);
    s.bluetooth_volume = Field::Known(10);
    r.send(s);
    r.drain();
    r.clock.set(1_000);
    s.bluetooth_power = Field::Known(true);
    s.bluetooth_volume = Field::Known(12);
    r.send(s);
    assert_eq!(r.texts(), ["Bluetooth power on."]);
    r.at(1_200);
    assert_eq!(r.texts(), ["Bluetooth volume 12 of 30."]);
}

#[test]
fn optional_tones() {
    let mut r = Rig::with_settings(Settings {
        tones: false,
        ..Settings::default()
    });
    r.send(snap([true, false], [58, 27]));
    r.drain();
    r.clock.set(2_000);
    r.send(snap([false, false], [58, 27]));
    let a = r.drain();
    assert_eq!(a[0].tone, ToneId::None);
    assert_eq!(a[0].text, "Host live.");
    r.at(45_000);
    assert!(r.drain().is_empty());
}
