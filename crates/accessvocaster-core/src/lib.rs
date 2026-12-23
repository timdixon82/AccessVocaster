//! State model, event diff, announcement policy, reminders and settings.
//!
//! Depends on `vocaster-protocol` only: no audio, no USB, no wall clock.
//! All time comes from an injected [`Clock`]. The core never builds a
//! protocol request; the reader does, and hands the core validated state.

#![forbid(unsafe_code)]

mod api;
mod clock;
mod events;
#[cfg(unix)]
mod launcher;
mod notice;
mod policy;
mod reader_line;
mod reminder;
mod settings;
mod state;
mod supervisor;

pub use api::{Core, FaultCode, OutputState, ReaderMessage, StatusView};
pub use clock::{Clock, ManualClock};
pub use events::{Event, diff};
#[cfg(all(unix, feature = "test-launcher"))]
pub use launcher::test_launcher::{MARKER as TEST_LAUNCHER_MARKER, TestLauncher};
#[cfg(unix)]
pub use launcher::{BundleLauncher, reader_path_for};
pub use policy::{Announcement, Priority, SupersedeGroup, ToneId};
pub use reader_line::{FIELD_KEYS, LineError, MAX_LINE_LEN, PROTOCOL_VERSION, parse_reader_line};
pub use settings::{
    GAIN_SETTLE_MS, HOTKEY_KEYS, Hotkey, MOD_COMMAND, MOD_CONTROL, MOD_OPTION, MOD_SHIFT,
    RATE_MAX_PERCENT, RATE_MIN_PERCENT, REMINDER_DEFAULT_SECONDS, REMINDER_MAX_SECONDS,
    REMINDER_MIN_SECONDS, SCHEMA_VERSION, Settings, SettingsError,
};
pub use state::{Link, MuteView, State};
pub use supervisor::{
    LaunchError, MAX_BAD_LINES_IN_A_ROW, ProcessEvent, RESTART_BACKOFF_MS, ReaderLauncher,
    ReaderProcess, ReaderSupervisor, WATCHDOG_MS as SUPERVISOR_WATCHDOG_MS,
};
pub use vocaster_protocol::Mic;
