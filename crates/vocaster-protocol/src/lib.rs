//! Pure protocol logic for the Focusrite Vocaster Two (tested with firmware 1769).
//!
//! No I/O, no clock, no dependencies. Written from `docs/protocol-facts.md`
//! only; no other driver source was consulted while writing it.
//!
//! A read can only be asked for through a [`RegisterId`]; the raw
//! `read_data` constructor is not public:
//!
//! ```compile_fail,E0624
//! let _ = vocaster_protocol::Request::read_data(1, 0, 8);
//! ```

#![forbid(unsafe_code)]

pub mod capability;
mod command;
mod device;
mod firmware;
mod packet;
mod registers;
mod snapshot;

#[cfg(test)]
mod property_tests;

pub use capability::TESTED_BCD_DEVICES;
pub use command::{Command, is_allowed_control_transfer};
pub use device::{DeviceError, FirmwareStatus, PRODUCT_ID, VENDOR_ID, check_device};
pub use firmware::{FirmwareId, FirmwareIdError, MAX_FIRMWARE_ID_LEN};
pub use packet::{
    HEADER_LEN, MAX_READ_LENGTH, ProtocolError, Request, SESSION_START_2_REPLY_LEN, validate_reply,
};
pub use registers::RegisterId;
pub use snapshot::{Field, Mic, MicState, RegisterReads, Snapshot};
