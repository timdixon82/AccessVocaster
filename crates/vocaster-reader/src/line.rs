//! The output type. It has no free-text field, so no identifier can ride in
//! it: numbers, booleans, the bounded firmware text and fixed words only.

use vocaster_protocol::{Field, FirmwareId, Mic, Snapshot};

/// Fault codes. Fixed words, the only text the reader writes to standard
/// error as well.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Fault {
    /// No Vocaster found.
    NotFound,
    /// Another program holds the control interface.
    Busy,
    /// Untested firmware. Not sent today: the core derives it.
    Untested,
    /// A reply failed validation.
    InvalidReply,
    /// A transfer failed.
    TransferError,
    /// A transfer timed out.
    Timeout,
}

impl Fault {
    /// The word on the wire.
    #[must_use]
    pub fn code(self) -> &'static str {
        match self {
            Fault::NotFound => "not_found",
            Fault::Busy => "busy",
            Fault::Untested => "untested",
            Fault::InvalidReply => "invalid_reply",
            Fault::TransferError => "transfer_error",
            Fault::Timeout => "timeout",
        }
    }
}

/// One output line.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Line {
    /// Validated state.
    Snapshot {
        /// Monotonic milliseconds when the read completed.
        t: u64,
        /// Bounded firmware identity.
        firmware: FirmwareId,
        /// The fields.
        snapshot: Snapshot,
    },
    /// A fault.
    Fault {
        /// Monotonic milliseconds.
        t: u64,
        /// The code.
        code: Fault,
    },
    /// Still alive.
    Heartbeat {
        /// Monotonic milliseconds.
        t: u64,
    },
}

fn flag(f: Field<bool>) -> &'static str {
    match f {
        Field::Known(true) => "true",
        Field::Known(false) => "false",
        Field::Unknown => "\"unknown\"",
    }
}

fn number(f: Field<u8>) -> String {
    match f {
        Field::Known(n) => n.to_string(),
        Field::Unknown => "\"unknown\"".to_owned(),
    }
}

impl Line {
    /// The line without its line end.
    #[must_use]
    pub fn encode(&self) -> String {
        match self {
            Line::Heartbeat { t } => format!("{{\"v\":1,\"t\":{t},\"kind\":\"heartbeat\"}}"),
            Line::Fault { t, code } => format!(
                "{{\"v\":1,\"t\":{t},\"kind\":\"fault\",\"code\":\"{}\"}}",
                code.code()
            ),
            Line::Snapshot {
                t,
                firmware,
                snapshot: s,
            } => {
                let [h, g] = &s.mics;
                let selection = match s.selection {
                    Field::Known(Mic::Host) => "\"host\"",
                    Field::Known(Mic::Guest) => "\"guest\"",
                    Field::Unknown => "\"unknown\"",
                };
                format!(
                    "{{\"v\":1,\"t\":{t},\"kind\":\"snapshot\",\"firmware\":\"{firmware}\",\"fields\":{{\
\"mute_host\":{},\"mute_guest\":{},\"gain_host\":{},\"gain_guest\":{},\
\"enhance_host\":{},\"enhance_guest\":{},\"auto_active_host\":{},\"auto_active_guest\":{},\
\"auto_result_host\":{},\"auto_result_guest\":{},\"phantom_host\":{},\"phantom_guest\":{},\
\"selection\":{selection},\"bt_power\":{},\"bt_volume\":{}}}}}",
                    flag(h.mute),
                    flag(g.mute),
                    number(h.gain_db),
                    number(g.gain_db),
                    flag(h.enhance),
                    flag(g.enhance),
                    flag(h.auto_gain_active),
                    flag(g.auto_gain_active),
                    flag(h.auto_gain_result),
                    flag(g.auto_gain_result),
                    flag(h.phantom),
                    flag(g.phantom),
                    flag(s.bluetooth_power),
                    number(s.bluetooth_volume),
                )
            }
        }
    }
}
