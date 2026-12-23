//! Device identity and the firmware lock.

use core::fmt;

/// USB vendor number.
pub const VENDOR_ID: u16 = 0x1235;
/// USB product number.
pub const PRODUCT_ID: u16 = 0x8217;
/// The only firmware (bcdDevice) number this project talks to: 1769 (0x06E9).
pub const SUPPORTED_BCD_DEVICE: u16 = 1769;

/// Why a device was refused.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DeviceError {
    /// Vendor or product number is not a Vocaster Two.
    NotSupportedDevice,
    /// Right device, firmware not on the capability table. Read nothing.
    UnsupportedFirmware {
        /// The bcdDevice number that was seen.
        found: u16,
    },
}

impl fmt::Display for DeviceError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            DeviceError::NotSupportedDevice => f.write_str("not a supported device"),
            DeviceError::UnsupportedFirmware { found } => {
                write!(f, "unsupported firmware {found}")
            }
        }
    }
}

impl std::error::Error for DeviceError {}

/// Firmware lock: accept only the known vendor, product and firmware.
///
/// # Errors
/// Returns [`DeviceError`] for any other device or firmware.
pub const fn check_device(vendor: u16, product: u16, bcd_device: u16) -> Result<(), DeviceError> {
    if vendor != VENDOR_ID || product != PRODUCT_ID {
        Err(DeviceError::NotSupportedDevice)
    } else if bcd_device != SUPPORTED_BCD_DEVICE {
        Err(DeviceError::UnsupportedFirmware { found: bcd_device })
    } else {
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn known_device_passes() {
        assert_eq!(check_device(0x1235, 0x8217, 1769), Ok(()));
        assert_eq!(SUPPORTED_BCD_DEVICE, 0x06E9);
    }

    #[test]
    fn other_firmware_is_refused() {
        assert_eq!(
            check_device(VENDOR_ID, PRODUCT_ID, 1770),
            Err(DeviceError::UnsupportedFirmware { found: 1770 })
        );
        assert!(check_device(VENDOR_ID, PRODUCT_ID, 0).is_err());
    }

    #[test]
    fn other_device_is_refused() {
        assert_eq!(
            check_device(0x1235, 0x8218, 1769),
            Err(DeviceError::NotSupportedDevice)
        );
        assert_eq!(
            check_device(0x0000, PRODUCT_ID, 1769),
            Err(DeviceError::NotSupportedDevice)
        );
    }
}
