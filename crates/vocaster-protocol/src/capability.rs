//! The capability table: where each field sits in a register, how its value
//! is checked, and whether it was confirmed by a physical change on the
//! device. Written from `docs/protocol-facts.md` only.
//!
//! One default table serves every firmware. There is no "no entry" path and
//! no run-time inference. A per-firmware override may be added to
//! [`OVERRIDES`] only with hardware evidence (security-review.md section 12,
//! item 8). Untested firmware uses the default table and yields only fields
//! whose evidence is [`Evidence::Confirmed`].

use crate::firmware::FirmwareId;
use crate::registers::RegisterId;
use crate::snapshot::Mic;

/// Firmware (bcdDevice) numbers this project has been tested with.
/// This is a record of testing, not a requirement. Add a number here only
/// after testing that firmware on a real unit. Currently: 1769 (0x06E9).
pub const TESTED_BCD_DEVICES: &[u16] = &[1769];

/// One readable field.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FieldId {
    /// Mute state of a microphone.
    Mute(Mic),
    /// Gain in decibels.
    Gain(Mic),
    /// Enhance on or off.
    Enhance(Mic),
    /// Auto Gain running.
    AutoGainActive(Mic),
    /// Auto Gain result flag.
    AutoGainResult(Mic),
    /// Phantom power.
    Phantom(Mic),
    /// Front-panel gain selection.
    Selection,
    /// Bluetooth power.
    BluetoothPower,
    /// Bluetooth volume.
    BluetoothVolume,
}

/// Whether a physical change on a real unit confirmed the field.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Evidence {
    /// Confirmed on hardware.
    Confirmed,
    /// Readable but not confirmed by a physical change.
    Unconfirmed,
}

/// How a byte is turned into a value. Anything outside is `Unknown`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Check {
    /// 0 or 1.
    Flag,
    /// One bit of the byte, any other bits ignored.
    Bit(u8),
    /// 0 up to and including the maximum.
    Max(u8),
    /// 0 (Host) or 1 (Guest). Other values are not named.
    Selection,
}

/// One table entry.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FieldSpec {
    /// Register the field is read from.
    pub register: RegisterId,
    /// Byte position inside the register data.
    pub byte: usize,
    /// Value check.
    pub check: Check,
    /// Evidence status.
    pub evidence: Evidence,
}

const fn spec(register: RegisterId, byte: usize, check: Check, evidence: Evidence) -> FieldSpec {
    FieldSpec {
        register,
        byte,
        check,
        evidence,
    }
}

use Check::{Bit, Flag, Max, Selection};
use Evidence::{Confirmed, Unconfirmed};
use FieldId::{
    AutoGainActive, AutoGainResult, BluetoothPower, BluetoothVolume, Enhance, Gain, Mute, Phantom,
};
use Mic::{Guest, Host};
use RegisterId::{Bluetooth, Inputs, Panel};

/// The default table, for every firmware.
pub const DEFAULT_TABLE: &[(FieldId, FieldSpec)] = &[
    (Mute(Host), spec(Inputs, 0, Flag, Confirmed)),
    (Mute(Guest), spec(Inputs, 1, Flag, Unconfirmed)),
    (AutoGainActive(Host), spec(Inputs, 2, Flag, Unconfirmed)),
    (AutoGainActive(Guest), spec(Inputs, 3, Flag, Unconfirmed)),
    (AutoGainResult(Host), spec(Inputs, 4, Flag, Unconfirmed)),
    (AutoGainResult(Guest), spec(Inputs, 5, Flag, Unconfirmed)),
    (Enhance(Host), spec(Inputs, 6, Flag, Confirmed)),
    (Enhance(Guest), spec(Inputs, 7, Flag, Confirmed)),
    (Phantom(Host), spec(Panel, 0, Bit(0), Unconfirmed)),
    (Phantom(Guest), spec(Panel, 0, Bit(1), Unconfirmed)),
    (Gain(Host), spec(Panel, 3, Max(70), Confirmed)),
    (Gain(Guest), spec(Panel, 4, Max(70), Confirmed)),
    (FieldId::Selection, spec(Panel, 18, Selection, Confirmed)),
    (BluetoothPower, spec(Bluetooth, 0, Flag, Unconfirmed)),
    (BluetoothVolume, spec(Bluetooth, 1, Max(30), Unconfirmed)),
];

/// An entry that replaces the default for one firmware identity.
#[derive(Clone, Copy, Debug)]
pub struct Override {
    /// Firmware identity text, such as "1769".
    pub firmware: &'static str,
    /// The field it replaces.
    pub field: FieldId,
    /// The replacement entry.
    pub spec: FieldSpec,
}

/// Per-firmware overrides. Empty: no tested firmware differs yet.
pub const OVERRIDES: &[Override] = &[];

/// The entry for a field on a firmware: an exact-identity override if one
/// exists, else the default table. Never a nearest-version guess.
#[must_use]
pub fn lookup(firmware: &FirmwareId, field: FieldId) -> Option<FieldSpec> {
    if let Some(o) = OVERRIDES
        .iter()
        .find(|o| o.field == field && o.firmware == firmware.as_str())
    {
        return Some(o.spec);
    }
    DEFAULT_TABLE
        .iter()
        .find(|(f, _)| *f == field)
        .map(|(_, s)| *s)
}

/// True when a field may be reported on this firmware: tested firmware
/// reports every validated field, untested firmware only confirmed ones.
#[must_use]
pub fn may_report(firmware: &FirmwareId, spec: &FieldSpec) -> bool {
    firmware.is_tested() || spec.evidence == Evidence::Confirmed
}

/// Read one field from register data. Bounds-checked: wrong data length,
/// a missing byte or a value outside the check gives `None`.
#[must_use]
pub fn decode(spec: &FieldSpec, data: &[u8]) -> Option<u8> {
    if data.len() != usize::from(spec.register.length()) {
        return None;
    }
    let byte = *data.get(spec.byte)?;
    match spec.check {
        Check::Flag => (byte <= 1).then_some(byte),
        Check::Bit(bit) => (bit < 8).then(|| (byte >> bit) & 1),
        Check::Max(max) => (byte <= max).then_some(byte),
        Check::Selection => (byte <= 1).then_some(byte),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_entry_fits_inside_its_register() {
        for (_, s) in DEFAULT_TABLE {
            assert!(s.byte < usize::from(s.register.length()));
        }
    }

    #[test]
    fn evidence_matches_the_facts_page() {
        let confirmed = |f| {
            lookup(
                &FirmwareId::from_status(crate::FirmwareStatus::Untested(0)),
                f,
            )
            .unwrap()
            .evidence
                == Confirmed
        };
        assert!(confirmed(Mute(Host)));
        assert!(!confirmed(Mute(Guest)));
        assert!(confirmed(Gain(Guest)));
        assert!(confirmed(Enhance(Host)));
        assert!(!confirmed(AutoGainActive(Host)));
        assert!(!confirmed(Phantom(Host)));
        assert!(!confirmed(BluetoothPower));
    }

    #[test]
    fn decode_checks_range_type_and_length() {
        let flag = spec(Inputs, 0, Flag, Confirmed);
        assert_eq!(decode(&flag, &[1, 0, 0, 0, 0, 0, 0, 0]), Some(1));
        assert_eq!(decode(&flag, &[2, 0, 0, 0, 0, 0, 0, 0]), None);
        assert_eq!(decode(&flag, &[1, 0, 0, 0, 0, 0, 0]), None);
        assert_eq!(decode(&flag, &[1, 0, 0, 0, 0, 0, 0, 0, 0]), None);
        let gain = spec(Panel, 3, Max(70), Confirmed);
        let mut p = [0u8; 27];
        p[3] = 70;
        assert_eq!(decode(&gain, &p), Some(70));
        p[3] = 71;
        assert_eq!(decode(&gain, &p), None);
        let bad_bit = spec(Panel, 0, Bit(8), Confirmed);
        assert_eq!(decode(&bad_bit, &[0; 27]), None);
    }
}
