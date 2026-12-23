//! State model, event diff, announcement policy, reminders and settings.
//!
//! Depends on `vocaster-protocol` only: no audio, no USB, no wall clock.
//! All time comes from an injected [`Clock`]. The core never builds a
//! protocol request; the reader does, and hands the core validated state.

#![forbid(unsafe_code)]

mod api;
mod clock;
mod events;
mod notice;
mod policy;
mod reminder;
mod settings;
mod state;

pub use api::{Core, FaultCode, OutputState, ReaderMessage};
pub use clock::{Clock, ManualClock};
pub use events::{Event, diff};
pub use policy::{Announcement, Priority, SupersedeGroup, ToneId};
pub use settings::{
    GAIN_SETTLE_MS, REMINDER_DEFAULT_SECONDS, REMINDER_MAX_SECONDS, REMINDER_MIN_SECONDS,
    SCHEMA_VERSION, Settings, SettingsError,
};
pub use state::{Link, MuteView, State};
