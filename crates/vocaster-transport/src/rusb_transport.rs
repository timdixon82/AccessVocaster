//! The real transport: libusb through the `rusb` crate, system-library mode.
//!
//! Uses only what the rules allow: enumerate by descriptor (no open, no
//! string descriptors, so no serial number or name is read), open the one
//! matching device, claim interface 3 and nothing else, control transfers
//! through the same gate as every other transport, and interrupt reads on the
//! control interface's endpoint. No reset, no set-configuration, no
//! set-alternate-setting and no kernel-driver detach are called anywhere.

use crate::device::{CONTROL_INTERFACE, check_transfer};
use crate::{DeviceInfo, InterfaceInfo, Transport, TransportError};
use rusb::{Context, Device, DeviceHandle, Direction, TransferType, UsbContext};
use std::time::Duration;
use vocaster_protocol::{PRODUCT_ID, VENDOR_ID};

/// Vendor-specific interface class.
const VENDOR_CLASS: u8 = 255;

/// bcdDevice from the decoded version libusb gives. libusb splits the four
/// BCD digits into major (two digits), minor and sub-minor.
#[must_use]
pub fn bcd_from_version(major: u8, minor: u8, sub_minor: u8) -> u16 {
    (u16::from(major / 10) << 12)
        | (u16::from(major % 10) << 8)
        | (u16::from(minor & 0xF) << 4)
        | u16::from(sub_minor & 0xF)
}

struct Claimed {
    handle: DeviceHandle<Context>,
    endpoint: u8,
    max_packet: usize,
}

/// The libusb transport.
pub struct RusbTransport {
    context: Option<Context>,
    claimed: Option<Claimed>,
}

impl Default for RusbTransport {
    fn default() -> Self {
        Self::new()
    }
}

impl RusbTransport {
    /// A transport with nothing open.
    #[must_use]
    pub fn new() -> Self {
        Self {
            context: None,
            claimed: None,
        }
    }
}

fn map_error(e: rusb::Error) -> TransportError {
    match e {
        rusb::Error::Timeout => TransportError::Timeout,
        rusb::Error::Busy | rusb::Error::Access => TransportError::Busy,
        rusb::Error::NoDevice | rusb::Error::NotFound => TransportError::NotFound,
        _ => TransportError::Io,
    }
}

/// The matching device's interface 3 description, if it fits the rules.
fn control_interface(device: &Device<Context>) -> Option<(InterfaceInfo, u8, usize)> {
    let config = device.active_config_descriptor().ok()?;
    let interface = config
        .interfaces()
        .find(|i| i.number() == CONTROL_INTERFACE)?;
    for desc in interface.descriptors() {
        if desc.class_code() != VENDOR_CLASS {
            continue;
        }
        let endpoint = desc.endpoint_descriptors().find(|e| {
            e.direction() == Direction::In && e.transfer_type() == TransferType::Interrupt
        });
        if let Some(e) = endpoint {
            return Some((
                InterfaceInfo {
                    number: CONTROL_INTERFACE,
                    class: desc.class_code(),
                    has_interrupt_in: true,
                },
                e.address(),
                usize::from(e.max_packet_size()),
            ));
        }
    }
    None
}

impl Transport for RusbTransport {
    fn open(&mut self) -> Result<DeviceInfo, TransportError> {
        self.close();
        if self.context.is_none() {
            self.context = Some(Context::new().map_err(map_error)?);
        }
        let context = self.context.as_ref().ok_or(TransportError::Io)?;
        let devices = context.devices().map_err(map_error)?;
        for device in devices.iter() {
            // Device descriptor only: vendor, product and version. No open yet.
            let Ok(desc) = device.device_descriptor() else {
                continue;
            };
            if desc.vendor_id() != VENDOR_ID || desc.product_id() != PRODUCT_ID {
                continue;
            }
            let v = desc.device_version();
            let bcd_device = bcd_from_version(v.major(), v.minor(), v.sub_minor());
            let Some((interface, endpoint, max_packet)) = control_interface(&device) else {
                return Err(TransportError::Io);
            };
            let handle = device.open().map_err(map_error)?;
            // A refused claim is the typed Busy error. It is never forced.
            handle
                .claim_interface(CONTROL_INTERFACE)
                .map_err(map_error)?;
            self.claimed = Some(Claimed {
                handle,
                endpoint,
                max_packet,
            });
            return Ok(DeviceInfo {
                vendor: desc.vendor_id(),
                product: desc.product_id(),
                bcd_device,
                interface,
            });
        }
        Err(TransportError::NotFound)
    }

    // Checks type, request and timeout only. The payload gate lives in
    // `Device`, the only caller.
    fn control_out(
        &mut self,
        request_type: u8,
        request: u8,
        data: &[u8],
        timeout: Duration,
    ) -> Result<(), TransportError> {
        check_transfer(request_type, request, timeout)?;
        let c = self.claimed.as_ref().ok_or(TransportError::NotOpen)?;
        let n = c
            .handle
            .write_control(
                request_type,
                request,
                0,
                u16::from(CONTROL_INTERFACE),
                data,
                timeout,
            )
            .map_err(map_error)?;
        if n == data.len() {
            Ok(())
        } else {
            Err(TransportError::Io)
        }
    }

    fn control_in(
        &mut self,
        request_type: u8,
        request: u8,
        max_len: usize,
        timeout: Duration,
    ) -> Result<Vec<u8>, TransportError> {
        check_transfer(request_type, request, timeout)?;
        let c = self.claimed.as_ref().ok_or(TransportError::NotOpen)?;
        let mut buf = vec![0u8; max_len];
        let n = c
            .handle
            .read_control(
                request_type,
                request,
                0,
                u16::from(CONTROL_INTERFACE),
                &mut buf,
                timeout,
            )
            .map_err(map_error)?;
        buf.truncate(n);
        Ok(buf)
    }

    fn wait_notification(&mut self, timeout: Duration) -> Result<Option<u32>, TransportError> {
        let c = self.claimed.as_ref().ok_or(TransportError::NotOpen)?;
        let mut buf = vec![0u8; c.max_packet.max(4)];
        match c.handle.read_interrupt(c.endpoint, &mut buf, timeout) {
            Ok(n) if n >= 4 => Ok(Some(u32::from_le_bytes([buf[0], buf[1], buf[2], buf[3]]))),
            Ok(_) | Err(rusb::Error::Timeout) => Ok(None),
            Err(e) => Err(map_error(e)),
        }
    }

    fn pause(&mut self, duration: Duration) {
        std::thread::sleep(duration);
    }

    fn close(&mut self) {
        if let Some(c) = self.claimed.take() {
            // Release only what was claimed. Errors are ignored: the device
            // may already be gone, and dropping the handle closes it.
            let _ = c.handle.release_interface(CONTROL_INTERFACE);
        }
    }
}

impl Drop for RusbTransport {
    fn drop(&mut self) {
        self.close();
    }
}

#[cfg(test)]
mod tests {
    use super::bcd_from_version;

    #[test]
    fn the_tested_firmware_round_trips() {
        // libusb decodes 0x06E9 as 6.14.9.
        assert_eq!(bcd_from_version(6, 14, 9), 0x06E9);
        assert_eq!(bcd_from_version(6, 14, 9), 1769);
    }

    #[test]
    fn two_digit_major_versions_decode() {
        assert_eq!(bcd_from_version(12, 3, 4), 0x1234);
    }
}
