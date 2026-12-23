//! Bounds-checked snapshot parser.
//!
//! The snapshot type has no field for a serial number, Bluetooth address or
//! device name, so those cannot be read, stored or logged. A field is
//! `Known` only when its register data has the exact length, the value
//! passes the table check, and the firmware may report it.

use crate::capability::{FieldId, decode, lookup, may_report};
use crate::firmware::FirmwareId;
use crate::registers::RegisterId;

/// A microphone input. Index 0 is Host, index 1 is Guest.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Mic {
    /// Input 0.
    Host,
    /// Input 1.
    Guest,
}

impl Mic {
    /// Both microphones, Host first.
    pub const BOTH: [Mic; 2] = [Mic::Host, Mic::Guest];

    /// Position in per-microphone arrays.
    #[must_use]
    pub const fn index(self) -> usize {
        match self {
            Mic::Host => 0,
            Mic::Guest => 1,
        }
    }
}

/// A value that was read and validated, or not.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Field<T> {
    /// Passed every check.
    Known(T),
    /// Missing, short, long, out of range, or not reportable. Never a guess.
    Unknown,
}

impl<T> Field<T> {
    /// The value, if known.
    #[must_use]
    pub fn known(self) -> Option<T> {
        match self {
            Field::Known(v) => Some(v),
            Field::Unknown => None,
        }
    }
}

/// State of one microphone.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MicState {
    /// True when muted.
    pub mute: Field<bool>,
    /// Gain in decibels, 0 to 70.
    pub gain_db: Field<u8>,
    /// Enhance on.
    pub enhance: Field<bool>,
    /// Auto Gain running.
    pub auto_gain_active: Field<bool>,
    /// Auto Gain result flag. What each value means is not confirmed.
    pub auto_gain_result: Field<bool>,
    /// Phantom power on.
    pub phantom: Field<bool>,
}

/// Everything read from the device. Deliberately has no identifier fields.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Snapshot {
    /// Host then Guest, see [`Mic::index`].
    pub mics: [MicState; 2],
    /// Which microphone the front-panel dial controls.
    pub selection: Field<Mic>,
    /// Bluetooth power. This is not proof that a phone is connected.
    pub bluetooth_power: Field<bool>,
    /// Bluetooth volume, 0 to 30.
    pub bluetooth_volume: Field<u8>,
}

impl MicState {
    /// Every field unknown.
    pub const UNKNOWN: MicState = MicState {
        mute: Field::Unknown,
        gain_db: Field::Unknown,
        enhance: Field::Unknown,
        auto_gain_active: Field::Unknown,
        auto_gain_result: Field::Unknown,
        phantom: Field::Unknown,
    };
}

impl Snapshot {
    /// Every field unknown.
    pub const UNKNOWN: Snapshot = Snapshot {
        mics: [MicState::UNKNOWN; 2],
        selection: Field::Unknown,
        bluetooth_power: Field::Unknown,
        bluetooth_volume: Field::Unknown,
    };

    /// Parse validated reply payloads. A group that is `None` gives
    /// `Unknown` for all of its fields.
    #[must_use]
    pub fn parse(firmware: &FirmwareId, reads: &RegisterReads<'_>) -> Snapshot {
        let get = |field: FieldId| -> Option<u8> {
            let spec = lookup(firmware, field)?;
            if !may_report(firmware, &spec) {
                return None;
            }
            decode(&spec, reads.get(spec.register)?)
        };
        let flag = |field| get(field).map_or(Field::Unknown, |v| Field::Known(v == 1));
        let mic = |m: Mic| MicState {
            mute: flag(FieldId::Mute(m)),
            gain_db: get(FieldId::Gain(m)).map_or(Field::Unknown, Field::Known),
            enhance: flag(FieldId::Enhance(m)),
            auto_gain_active: flag(FieldId::AutoGainActive(m)),
            auto_gain_result: flag(FieldId::AutoGainResult(m)),
            phantom: flag(FieldId::Phantom(m)),
        };
        Snapshot {
            mics: [mic(Mic::Host), mic(Mic::Guest)],
            selection: match get(FieldId::Selection) {
                Some(0) => Field::Known(Mic::Host),
                Some(1) => Field::Known(Mic::Guest),
                _ => Field::Unknown,
            },
            bluetooth_power: flag(FieldId::BluetoothPower),
            bluetooth_volume: get(FieldId::BluetoothVolume).map_or(Field::Unknown, Field::Known),
        }
    }
}

/// Validated reply payloads, one per register. `None` means not read.
#[derive(Clone, Copy, Debug, Default)]
pub struct RegisterReads<'a> {
    /// Payload of [`RegisterId::Inputs`].
    pub inputs: Option<&'a [u8]>,
    /// Payload of [`RegisterId::Panel`].
    pub panel: Option<&'a [u8]>,
    /// Payload of [`RegisterId::Bluetooth`].
    pub bluetooth: Option<&'a [u8]>,
}

impl<'a> RegisterReads<'a> {
    /// The payload for a register.
    #[must_use]
    pub fn get(&self, register: RegisterId) -> Option<&'a [u8]> {
        match register {
            RegisterId::Inputs => self.inputs,
            RegisterId::Panel => self.panel,
            RegisterId::Bluetooth => self.bluetooth,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use Field::{Known, Unknown};

    fn id(text: &str) -> FirmwareId {
        FirmwareId::parse(text.as_bytes()).unwrap()
    }

    fn good_inputs() -> [u8; 8] {
        // mute 1,0; auto active 0,1; result 0,0; enhance 1,0
        [1, 0, 0, 1, 0, 0, 1, 0]
    }

    fn good_panel() -> [u8; 27] {
        let mut p = [0u8; 27];
        p[0] = 0b10;
        p[3] = 58;
        p[4] = 27;
        p[18] = 1;
        p
    }

    #[test]
    fn tested_firmware_reports_every_validated_field() {
        let (i, p, b) = (good_inputs(), good_panel(), [1u8, 12]);
        let reads = RegisterReads {
            inputs: Some(&i),
            panel: Some(&p),
            bluetooth: Some(&b),
        };
        let s = Snapshot::parse(&id("1769"), &reads);
        assert_eq!(s.mics[0].mute, Known(true));
        assert_eq!(s.mics[1].mute, Known(false));
        assert_eq!(s.mics[0].gain_db, Known(58));
        assert_eq!(s.mics[1].gain_db, Known(27));
        assert_eq!(s.mics[1].auto_gain_active, Known(true));
        assert_eq!(s.mics[0].phantom, Known(false));
        assert_eq!(s.mics[1].phantom, Known(true));
        assert_eq!(s.selection, Known(Mic::Guest));
        assert_eq!(s.bluetooth_power, Known(true));
        assert_eq!(s.bluetooth_volume, Known(12));
    }

    #[test]
    fn untested_firmware_reports_only_confirmed_fields() {
        let (i, p, b) = (good_inputs(), good_panel(), [1u8, 12]);
        let reads = RegisterReads {
            inputs: Some(&i),
            panel: Some(&p),
            bluetooth: Some(&b),
        };
        for text in ["1770", "0", "abc", "1769 ", "\u{e9}"] {
            let s = Snapshot::parse(&id(text), &reads);
            assert_eq!(s.mics[0].mute, Known(true), "{text}");
            assert_eq!(s.mics[1].mute, Unknown, "{text}");
            assert_eq!(s.mics[0].gain_db, Known(58));
            assert_eq!(s.mics[0].enhance, Known(true));
            assert_eq!(s.mics[0].auto_gain_active, Unknown);
            assert_eq!(s.mics[0].phantom, Unknown);
            assert_eq!(s.selection, Known(Mic::Guest));
            assert_eq!(s.bluetooth_power, Unknown);
            assert_eq!(s.bluetooth_volume, Unknown);
        }
    }

    #[test]
    fn short_long_missing_and_out_of_range_give_unknown() {
        let fw = id("1769");
        let none = Snapshot::parse(&fw, &RegisterReads::default());
        assert_eq!(none, Snapshot::UNKNOWN);

        let short = [1u8, 0, 0];
        let long = [1u8; 9];
        for data in [&short[..], &long[..], &[][..]] {
            let reads = RegisterReads {
                inputs: Some(data),
                ..RegisterReads::default()
            };
            assert_eq!(Snapshot::parse(&fw, &reads), Snapshot::UNKNOWN);
        }

        let mut i = good_inputs();
        i[0] = 2; // out of range for a flag
        let mut p = good_panel();
        p[3] = 71; // gain above 70
        p[18] = 3; // selection value not named
        let reads = RegisterReads {
            inputs: Some(&i),
            panel: Some(&p),
            bluetooth: Some(&[0, 31]),
        };
        let s = Snapshot::parse(&fw, &reads);
        assert_eq!(s.mics[0].mute, Unknown);
        assert_eq!(s.mics[1].mute, Known(false));
        assert_eq!(s.mics[0].gain_db, Unknown);
        assert_eq!(s.mics[1].gain_db, Known(27));
        assert_eq!(s.selection, Unknown);
        assert_eq!(s.bluetooth_volume, Unknown);
    }

    #[test]
    fn snapshot_has_no_identifier_fields() {
        // Exhaustive destructuring (no `..`): adding a field, such as a
        // serial number or address, stops this compiling and forces review.
        let Snapshot {
            mics,
            selection: _,
            bluetooth_power: _,
            bluetooth_volume: _,
        } = Snapshot::UNKNOWN;
        let [
            MicState {
                mute: _,
                gain_db: _,
                enhance: _,
                auto_gain_active: _,
                auto_gain_result: _,
                phantom: _,
            },
            _,
        ] = mics;
    }
}
