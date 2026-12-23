//! The USB transport for the reader, and the rules every transfer obeys.
//!
//! [`Transport`] is the small trait a USB layer implements. [`Device`] is the
//! only way the reader talks to it: it enforces the project rules in code
//! (security-review sections 1, 3 and 12) whatever the transport underneath
//! does. [`SimTransport`] (feature `sim`) is the recording transport used by
//! every test, and `RusbTransport` (feature `rusb`) is the real one.
//!
//! The rules, each with a test:
//!
//! 1. Only a vendor and product on the capability table is accepted. No
//!    serial number, Bluetooth address or device name is read or stored.
//! 2. Only interface 3 (vendor class, with an interrupt-in endpoint) is
//!    claimed. No reset, set-configuration, set-alternate or driver detach
//!    exists in the trait, so none can be called.
//! 3. A control transfer whose request or direction is not one of the three
//!    known pairs is refused before it reaches the transport.
//! 4. Every transfer has a timeout of one second at most, and one exchange
//!    (send, wait, receive) takes one second at most.
//! 5. A reply longer than the declared buffer, or with a nonzero error field,
//!    is refused. A session-start command is sent at most once per open.
//! 6. A busy claim is the typed error [`TransportError::Busy`]. It is never
//!    forced.
//! 7. An untested firmware changes none of the above.

#![forbid(unsafe_code)]

mod device;
mod error;
#[cfg(feature = "rusb")]
mod rusb_transport;
#[cfg(feature = "sim")]
pub mod sim;

pub use device::{
    CONTROL_INTERFACE, Device, EXCHANGE_TRANSFER_TIMEOUT, MAX_TRANSFER_TIMEOUT, NOTIFICATION_POLL,
    NOTIFICATION_POLLS, check_transfer,
};
pub use error::{Refusal, TransportError};
#[cfg(feature = "rusb")]
pub use rusb_transport::RusbTransport;
#[cfg(feature = "sim")]
pub use sim::SimTransport;

use std::time::Duration;

/// What a transport found when it opened a device. Only fields needed to
/// match the device and to check the interface: nothing that identifies a
/// unit.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DeviceInfo {
    /// USB vendor number.
    pub vendor: u16,
    /// USB product number.
    pub product: u16,
    /// Firmware number (bcdDevice).
    pub bcd_device: u16,
    /// The control interface that was claimed.
    pub interface: InterfaceInfo,
}

/// The interface a transport claimed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InterfaceInfo {
    /// Interface number.
    pub number: u8,
    /// Interface class (255 is vendor specific).
    pub class: u8,
    /// True when the interface has an interrupt-in endpoint.
    pub has_interrupt_in: bool,
}

/// A USB layer. Deliberately small: there is no reset, no configuration
/// change, no alternate setting, no driver detach and no write to any
/// interface but the control interface, so none of those can be called.
pub trait Transport {
    /// Find a device on the table's vendor and product, claim the control
    /// interface (and nothing else), and describe what was claimed.
    ///
    /// # Errors
    /// [`TransportError::NotFound`] when no device is present,
    /// [`TransportError::Busy`] when the claim is refused, other errors for
    /// I/O failures.
    fn open(&mut self) -> Result<DeviceInfo, TransportError>;

    /// Send `data` to the control interface (host to device).
    ///
    /// The transport checks the request type, request and timeout only. It
    /// does not check the payload: the closed set of commands is enforced by
    /// [`Device`], which must be the only caller.
    ///
    /// # Errors
    /// [`TransportError::Timeout`] or [`TransportError::Io`].
    fn control_out(
        &mut self,
        request_type: u8,
        request: u8,
        data: &[u8],
        timeout: Duration,
    ) -> Result<(), TransportError>;

    /// Read up to `max_len` bytes from the control interface (device to host).
    ///
    /// # Errors
    /// [`TransportError::Timeout`] or [`TransportError::Io`].
    fn control_in(
        &mut self,
        request_type: u8,
        request: u8,
        max_len: usize,
        timeout: Duration,
    ) -> Result<Vec<u8>, TransportError>;

    /// Wait for a notification on the interrupt-in endpoint. Returns its first
    /// four bytes as a little-endian number, or `None` if the wait timed out.
    ///
    /// # Errors
    /// [`TransportError::Io`] when the device is gone.
    fn wait_notification(&mut self, timeout: Duration) -> Result<Option<u32>, TransportError>;

    /// Wait without doing anything. A simulated transport moves its virtual
    /// time instead of sleeping.
    fn pause(&mut self, duration: Duration);

    /// Release the claim. Safe to call when nothing is open.
    fn close(&mut self);
}
