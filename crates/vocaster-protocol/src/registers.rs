//! The closed set of registers this project reads.

/// The only registers a read can ask for. There is no constructor from a
/// raw offset, so an arbitrary address cannot be built (security-review.md,
/// amendments). Offsets and lengths come from `docs/protocol-facts.md`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum RegisterId {
    /// Per-input flags: mute, Auto Gain active, Auto Gain result, Enhance.
    Inputs,
    /// Phantom power bits, gain for both inputs and the front-panel selection.
    Panel,
    /// Bluetooth power and volume.
    Bluetooth,
}

impl RegisterId {
    /// Every register that may be read.
    pub const ALL: [RegisterId; 3] = [RegisterId::Inputs, RegisterId::Panel, RegisterId::Bluetooth];

    /// Start offset of the register on the device.
    #[must_use]
    pub const fn offset(self) -> u32 {
        match self {
            RegisterId::Inputs => 0x1BE,
            RegisterId::Panel => 0x9C,
            RegisterId::Bluetooth => 0xBE,
        }
    }

    /// Exact number of bytes a read returns.
    #[must_use]
    pub const fn length(self) -> u16 {
        match self {
            RegisterId::Inputs => 8,
            RegisterId::Panel => 27,
            RegisterId::Bluetooth => 2,
        }
    }

    /// The allow-list check: the register for an offset and length, or
    /// `None` for anything else.
    #[must_use]
    pub fn from_offset_length(offset: u32, length: u16) -> Option<Self> {
        Self::ALL
            .into_iter()
            .find(|r| r.offset() == offset && r.length() == length)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_three_known_pairs_are_allowed() {
        for r in RegisterId::ALL {
            assert_eq!(
                RegisterId::from_offset_length(r.offset(), r.length()),
                Some(r)
            );
        }
        assert_eq!(RegisterId::from_offset_length(0x1BE, 9), None);
        assert_eq!(RegisterId::from_offset_length(0x1BF, 8), None);
        assert_eq!(RegisterId::from_offset_length(0, 0), None);
    }

    #[test]
    fn lengths_fit_the_read_cap() {
        for r in RegisterId::ALL {
            assert!(r.length() >= 1 && r.length() <= crate::MAX_READ_LENGTH);
        }
    }
}
