//! Transport errors. Typed, with no free text that could carry an identifier.

use core::fmt;
use vocaster_protocol::ProtocolError;

/// Why the rules refused something before it reached the device.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    /// Request number or direction is not one of the known pairs.
    ForbiddenTransfer,
    /// Timeout is zero or above one second.
    BadTimeout,
    /// Vendor or product is not on the capability table.
    NotSupportedDevice,
    /// The claimed interface is not interface 3, not vendor class, or has no
    /// interrupt-in endpoint.
    WrongInterface,
    /// A session-start command was already sent on this open.
    SessionStartRepeated,
}

/// Why a transport call failed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TransportError {
    /// No Vocaster is present.
    NotFound,
    /// Another program holds the control interface. Never forced.
    Busy,
    /// A transfer timed out.
    Timeout,
    /// The device is gone or a transfer failed.
    Io,
    /// The reply failed a structural check.
    InvalidReply(ProtocolError),
    /// The rules refused the call.
    Refused(Refusal),
    /// The device is not open.
    NotOpen,
}

impl fmt::Display for TransportError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            TransportError::NotFound => f.write_str("device not found"),
            TransportError::Busy => f.write_str("control interface is busy"),
            TransportError::Timeout => f.write_str("transfer timed out"),
            TransportError::Io => f.write_str("transfer failed"),
            TransportError::InvalidReply(e) => write!(f, "invalid reply: {e}"),
            TransportError::Refused(r) => write!(f, "refused: {r:?}"),
            TransportError::NotOpen => f.write_str("device not open"),
        }
    }
}

impl std::error::Error for TransportError {}
