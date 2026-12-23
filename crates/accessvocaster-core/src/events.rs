//! Event diff between two states.

use crate::state::{Link, MuteView, State};
use vocaster_protocol::{Field, Mic};

/// Something that changed and may be announced.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Event {
    /// The device is now being read.
    Connected,
    /// The device is no longer being read.
    Disconnected,
    /// Another program holds the control interface.
    Busy,
    /// Mute changed, including to or from unknown.
    Mute {
        /// Microphone.
        mic: Mic,
        /// New view.
        view: MuteView,
    },
    /// Gain changed (announced after it settles).
    Gain {
        /// Microphone.
        mic: Mic,
        /// Decibels.
        db: u8,
    },
    /// The front-panel selection changed.
    Selected(Mic),
    /// Enhance changed.
    Enhance {
        /// Microphone.
        mic: Mic,
        /// New state.
        on: bool,
    },
    /// Phantom power changed.
    Phantom {
        /// Microphone.
        mic: Mic,
        /// New state.
        on: bool,
    },
    /// Auto Gain started.
    AutoGainStarted(Mic),
    /// Auto Gain finished.
    AutoGainFinished(Mic),
    /// Bluetooth power changed.
    BluetoothPower(bool),
    /// Bluetooth volume changed (announced after it settles).
    BluetoothVolume(u8),
    /// The reader process was restarted.
    ReaderRestarted,
    /// The output device was lost.
    OutputLost,
    /// The output device came back.
    OutputResumed,
}

fn changed<T: PartialEq + Copy>(prev: Field<T>, next: Field<T>) -> Option<T> {
    match (prev, next) {
        (Field::Known(a), Field::Known(b)) if a != b => Some(b),
        _ => None,
    }
}

/// Events for a move from `prev` to `next`. Link changes yield one event
/// and nothing else. Only fields known on both sides count, except mute,
/// which also reports a change to or from unknown.
#[must_use]
pub fn diff(prev: &State, next: &State) -> Vec<Event> {
    match (prev.link, next.link) {
        (Link::Disconnected, Link::Connected) => return vec![Event::Connected],
        (Link::Connected, Link::Disconnected) => return vec![Event::Disconnected],
        (Link::Disconnected, Link::Disconnected) => {
            return if next.busy && !prev.busy {
                vec![Event::Busy]
            } else {
                Vec::new()
            };
        }
        (Link::Connected, Link::Connected) => {}
    }
    let (p, n) = (&prev.snapshot, &next.snapshot);
    let mut out = Vec::new();
    for mic in Mic::BOTH {
        let (pm, nm) = (&p.mics[mic.index()], &n.mics[mic.index()]);
        let (pv, nv) = (prev.mute(mic), next.mute(mic));
        if pv != nv {
            out.push(Event::Mute { mic, view: nv });
        }
        if let Some(db) = changed(pm.gain_db, nm.gain_db) {
            out.push(Event::Gain { mic, db });
        }
        if let Some(on) = changed(pm.enhance, nm.enhance) {
            out.push(Event::Enhance { mic, on });
        }
        if let Some(on) = changed(pm.phantom, nm.phantom) {
            out.push(Event::Phantom { mic, on });
        }
        match changed(pm.auto_gain_active, nm.auto_gain_active) {
            Some(true) => out.push(Event::AutoGainStarted(mic)),
            Some(false) => out.push(Event::AutoGainFinished(mic)),
            None => {}
        }
    }
    if let Some(mic) = changed(p.selection, n.selection) {
        out.push(Event::Selected(mic));
    }
    if let Some(on) = changed(p.bluetooth_power, n.bluetooth_power) {
        out.push(Event::BluetoothPower(on));
    }
    if let Some(v) = changed(p.bluetooth_volume, n.bluetooth_volume) {
        out.push(Event::BluetoothVolume(v));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use vocaster_protocol::Snapshot;

    fn connected(f: impl FnOnce(&mut Snapshot)) -> State {
        let mut s = Snapshot::UNKNOWN;
        f(&mut s);
        State {
            link: Link::Connected,
            snapshot: s,
            busy: false,
        }
    }

    #[test]
    fn link_changes_yield_one_event() {
        let on = connected(|s| s.mics[0].mute = Field::Known(true));
        assert_eq!(diff(&State::DISCONNECTED, &on), vec![Event::Connected]);
        assert_eq!(diff(&on, &State::DISCONNECTED), vec![Event::Disconnected]);
        assert!(diff(&State::DISCONNECTED, &State::DISCONNECTED).is_empty());
        let busy = State {
            busy: true,
            ..State::DISCONNECTED
        };
        assert_eq!(diff(&State::DISCONNECTED, &busy), vec![Event::Busy]);
        assert!(diff(&busy, &busy).is_empty());
    }

    #[test]
    fn mute_reports_unknown_transitions_but_other_fields_need_both_known() {
        let live = connected(|s| {
            s.mics[0].mute = Field::Known(false);
            s.mics[0].gain_db = Field::Known(10);
        });
        let unknown = connected(|_| {});
        assert_eq!(
            diff(&live, &unknown),
            vec![Event::Mute {
                mic: Mic::Host,
                view: MuteView::Unknown
            }]
        );
        assert_eq!(
            diff(&unknown, &live),
            vec![Event::Mute {
                mic: Mic::Host,
                view: MuteView::Live
            }]
        );
    }

    #[test]
    fn auto_gain_start_and_finish() {
        let off = connected(|s| s.mics[1].auto_gain_active = Field::Known(false));
        let on = connected(|s| s.mics[1].auto_gain_active = Field::Known(true));
        assert_eq!(diff(&off, &on), vec![Event::AutoGainStarted(Mic::Guest)]);
        assert_eq!(diff(&on, &off), vec![Event::AutoGainFinished(Mic::Guest)]);
    }
}
