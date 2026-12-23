//! Firmware identity text. Untrusted input: bounded, UTF-8 validated.

use crate::capability::TESTED_BCD_DEVICES;
use crate::device::FirmwareStatus;
use core::fmt;

/// Longest identity text accepted, in bytes.
pub const MAX_FIRMWARE_ID_LEN: usize = 32;

/// Why identity text was refused.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FirmwareIdError {
    /// No bytes.
    Empty,
    /// More than [`MAX_FIRMWARE_ID_LEN`] bytes.
    TooLong,
    /// Not valid UTF-8.
    NotUtf8,
    /// Contains a control character.
    ControlCharacter,
}

/// A bounded firmware identity, such as "1769". It is a version string, not
/// a serial number. Only this bounded form is ever logged or stored.
#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct FirmwareId(String);

impl FirmwareId {
    /// Validate identity text received from outside the process.
    ///
    /// # Errors
    /// [`FirmwareIdError`] when the text is empty, too long, not UTF-8 or
    /// holds a control character.
    pub fn parse(bytes: &[u8]) -> Result<Self, FirmwareIdError> {
        if bytes.is_empty() {
            return Err(FirmwareIdError::Empty);
        }
        if bytes.len() > MAX_FIRMWARE_ID_LEN {
            return Err(FirmwareIdError::TooLong);
        }
        let text = core::str::from_utf8(bytes).map_err(|_| FirmwareIdError::NotUtf8)?;
        if text.chars().any(char::is_control) {
            return Err(FirmwareIdError::ControlCharacter);
        }
        Ok(Self(text.to_owned()))
    }

    /// The identity for a firmware number read from the USB descriptor.
    #[must_use]
    pub fn from_status(status: FirmwareStatus) -> Self {
        let (FirmwareStatus::Tested(n) | FirmwareStatus::Untested(n)) = status;
        Self(n.to_string())
    }

    /// The bounded text.
    #[must_use]
    pub fn as_str(&self) -> &str {
        &self.0
    }

    /// True when this identity is on the tested-with list.
    #[must_use]
    pub fn is_tested(&self) -> bool {
        TESTED_BCD_DEVICES.iter().any(|n| n.to_string() == self.0)
    }
}

impl fmt::Display for FirmwareId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounds_and_validation() {
        assert_eq!(FirmwareId::parse(b""), Err(FirmwareIdError::Empty));
        assert_eq!(
            FirmwareId::parse(&[b'1'; 33]),
            Err(FirmwareIdError::TooLong)
        );
        assert!(FirmwareId::parse(&[b'1'; 32]).is_ok());
        assert_eq!(
            FirmwareId::parse(&[0xFF, 0xFE]),
            Err(FirmwareIdError::NotUtf8)
        );
        assert_eq!(
            FirmwareId::parse(b"17\n9"),
            Err(FirmwareIdError::ControlCharacter)
        );
    }

    #[test]
    fn tested_list_matches_by_text() {
        assert!(FirmwareId::parse(b"1769").unwrap().is_tested());
        assert!(!FirmwareId::parse(b"1770").unwrap().is_tested());
        assert!(!FirmwareId::parse(b"01769").unwrap().is_tested());
        assert!(FirmwareId::from_status(FirmwareStatus::Tested(1769)).is_tested());
        assert!(!FirmwareId::from_status(FirmwareStatus::Untested(5)).is_tested());
    }
}
