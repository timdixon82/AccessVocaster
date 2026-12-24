//! The reader helper: the only code that touches USB.
//!
//! It reads the Vocaster through a [`vocaster_transport::Device`] and writes
//! JSON lines (`docs/reader-protocol.md`, version 1) to standard output. It
//! has no network code, opens no file except the USB device, and never
//! supervises itself: the core starts, watches and kills it.

#![forbid(unsafe_code)]

mod clock;
mod line;
mod machine;

#[cfg(feature = "sim")]
pub use clock::SimClock;
pub use clock::{Clock, SystemClock};
pub use line::{Fault, Line};
pub use machine::{
    BUSY_BACKOFF_MS, FAULT_BACKOFF_MS, HEARTBEAT_MS, MAX_BAD_REPLIES, NOTIFICATION_MAP, POLL_MS,
    Reader, SEARCH_MS, State,
};
