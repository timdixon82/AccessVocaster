//! Device identity and firmware status.

use core::fmt;

/// USB vendor number.
pub const VENDOR_ID: u16 = 0x1235;
/// USB product number.
pub const PRODUCT_ID: u16 = 0x8217;
/// Firmware (bcdDevice) numbers this project has been tested with.
/// This is a record of testing, not a requirement. Add a number here only
/// after testing that firmware on a real unit. Currently: 1769 (0x06E9).
pub const TESTED_BCD_DEVICES: &[u16] = &[1769];

/// Why a device was refused.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DeviceError {
    /// Vendor or product number is not a Vocaster Two.
    NotSupportedDevice,
}

impl fmt::Display for DeviceError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            DeviceError::NotSupportedDevice => f.write_str("not a supported device"),
        }
    }
}

impl std::error::Error for DeviceError {}

/// Whether the firmware has been tested. A later layer should announce
/// [`FirmwareStatus::Untested`] once, naming the firmware number.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FirmwareStatus {
    /// Firmware is on the tested list.
    Tested(u16),
    /// Firmware is not on the tested list. Reading continues.
    Untested(u16),
}

/// Accept a Vocaster Two of any firmware and report whether it was tested.
///
/// # Errors
/// Returns [`DeviceError`] if vendor or product does not match.
pub fn check_device(
    vendor: u16,
    product: u16,
    bcd_device: u16,
) -> Result<FirmwareStatus, DeviceError> {
    if vendor != VENDOR_ID || product != PRODUCT_ID {
        Err(DeviceError::NotSupportedDevice)
    } else if TESTED_BCD_DEVICES.contains(&bcd_device) {
        Ok(FirmwareStatus::Tested(bcd_device))
    } else {
        Ok(FirmwareStatus::Untested(bcd_device))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tested_firmware_is_reported_tested() {
        assert_eq!(
            check_device(0x1235, 0x8217, 1769),
            Ok(FirmwareStatus::Tested(1769))
        );
        assert_eq!(TESTED_BCD_DEVICES, &[0x06E9]);
    }

    #[test]
    fn other_firmware_is_accepted_as_untested() {
        assert_eq!(
            check_device(VENDOR_ID, PRODUCT_ID, 1770),
            Ok(FirmwareStatus::Untested(1770))
        );
        assert_eq!(
            check_device(VENDOR_ID, PRODUCT_ID, 0),
            Ok(FirmwareStatus::Untested(0))
        );
    }

    #[test]
    fn wrong_product_or_vendor_is_refused() {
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
