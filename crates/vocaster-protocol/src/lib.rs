//! Pure protocol logic for the Focusrite Vocaster Two, firmware 1769.
//!
//! No I/O, no clock, no dependencies. Written from `docs/protocol-facts.md`
//! only; no other driver source was consulted while writing it.

#![forbid(unsafe_code)]

mod command;
mod device;
mod packet;

pub use command::{Command, is_allowed_control_transfer};
pub use device::{DeviceError, PRODUCT_ID, SUPPORTED_BCD_DEVICE, VENDOR_ID, check_device};
pub use packet::{
    HEADER_LEN, MAX_READ_LENGTH, ProtocolError, Request, SESSION_START_2_REPLY_LEN, validate_reply,
};
