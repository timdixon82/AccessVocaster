//! The state model: known, unknown or disconnected. Unknown never equals
//! unmuted.

use vocaster_protocol::{Field, Mic, Snapshot};

/// Whether the device is being read.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Link {
    /// No device is being read. Every field is unknown.
    Disconnected,
    /// The device is being read.
    Connected,
}

/// What the app believes about the device.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct State {
    /// Connection.
    pub link: Link,
    /// Last validated fields. All unknown when disconnected.
    pub snapshot: Snapshot,
    /// Another program holds the control interface.
    pub busy: bool,
}

impl State {
    /// Nothing is known and nothing is connected.
    pub const DISCONNECTED: State = State {
        link: Link::Disconnected,
        snapshot: Snapshot::UNKNOWN,
        busy: false,
    };

    /// The mute view for one microphone.
    #[must_use]
    pub fn mute(&self, mic: Mic) -> MuteView {
        if self.link == Link::Disconnected {
            return MuteView::Unknown;
        }
        match self.snapshot.mics[mic.index()].mute {
            Field::Known(true) => MuteView::Muted,
            Field::Known(false) => MuteView::Live,
            Field::Unknown => MuteView::Unknown,
        }
    }
}

/// Mute as the user hears it. Unknown is its own state.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MuteView {
    /// Known muted.
    Muted,
    /// Known unmuted ("live").
    Live,
    /// Not known.
    Unknown,
}

impl MuteView {
    /// The word spoken, from design.md section 7.
    #[must_use]
    pub fn word(self) -> &'static str {
        match self {
            MuteView::Muted => "muted",
            MuteView::Live => "live",
            MuteView::Unknown => "state unknown",
        }
    }
}

/// Name spoken for a microphone.
#[must_use]
pub fn mic_name(mic: Mic) -> &'static str {
    match mic {
        Mic::Host => "Host",
        Mic::Guest => "Guest",
    }
}
