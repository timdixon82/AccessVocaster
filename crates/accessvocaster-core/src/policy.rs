//! Announcement policy (design.md section 6.2): priorities, collapsing of
//! rapid changes, and interruption. The front end never decides priority.

use crate::events::Event;
use crate::settings::Settings;
use crate::state::{MuteView, State, mic_name};
use vocaster_protocol::Mic;

/// Which tone to play. The front end maps each to a pre-rendered sound.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ToneId {
    /// No tone.
    None,
    /// Muted.
    Muted,
    /// Unmuted.
    Unmuted,
    /// Muted reminder.
    Reminder,
    /// Gain settled, Host.
    GainHost,
    /// Gain settled, Guest.
    GainGuest,
    /// Host selected.
    SelectedHost,
    /// Guest selected.
    SelectedGuest,
    /// Enhance on.
    EnhanceOn,
    /// Enhance off.
    EnhanceOff,
    /// Auto Gain started.
    AutoGainStart,
    /// Auto Gain finished.
    AutoGainResult,
    /// Vocaster connected.
    Connected,
    /// Vocaster disconnected.
    Disconnected,
    /// Output resumed.
    OutputResumed,
}

/// Importance. A mute announcement interrupts anything that is not mute.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Priority {
    /// Mute reminder tone.
    Reminder,
    /// Gain, selection, Enhance and similar.
    Normal,
    /// Connection and error states.
    Status,
    /// Mute and unmute. Never dropped.
    Mute,
}

/// A newer announcement replaces any queued one in the same group.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SupersedeGroup {
    /// Mute state of one microphone.
    Mute(Mic),
    /// Gain of one microphone.
    Gain(Mic),
    /// Enhance of one microphone.
    Enhance(Mic),
    /// Front-panel selection.
    Selection,
    /// Reminder for one microphone.
    Reminder(Mic),
    /// Connection and output state.
    Connection,
    /// Never replaced.
    None,
}

/// One thing for the front end to play.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Announcement {
    /// Identifier to pass back to `announcement_done`.
    pub id: u64,
    /// Tone to play, possibly none.
    pub tone: ToneId,
    /// Key of the pre-rendered phrase. Empty when there is nothing to speak.
    pub phrase_key: &'static str,
    /// Text to speak when no pre-rendered phrase exists, and to show.
    pub text: String,
    /// Importance.
    pub priority: Priority,
    /// Supersede group.
    pub group: SupersedeGroup,
    /// True for the untested-firmware notice.
    pub untested_notice: bool,
}

/// Most announcements held at once.
const MAX_QUEUED: usize = 32;

/// Waiting and playing announcements.
#[derive(Debug, Default)]
pub struct Queue {
    items: Vec<Announcement>,
    playing: Option<(u64, Priority)>,
    next_id: u64,
}

impl Queue {
    /// Add an announcement. Queued ones in the same group are replaced, so
    /// rapid toggles collapse to the final state. Mute is never dropped.
    pub fn push(&mut self, mut a: Announcement) -> u64 {
        if a.group != SupersedeGroup::None {
            self.items.retain(|q| q.group != a.group);
        }
        while self.items.len() >= MAX_QUEUED {
            // Oldest of the lowest priority goes first.
            let lowest = self.items.iter().map(|q| q.priority).min();
            if let Some(pos) = self.items.iter().position(|q| Some(q.priority) == lowest) {
                self.items.remove(pos);
            }
        }
        self.next_id += 1;
        a.id = self.next_id;
        let id = a.id;
        self.items.push(a);
        id
    }

    /// The announcement to start now, if any. While something plays, only a
    /// mute announcement over a non-mute one is returned (interrupt).
    pub fn take(&mut self) -> Option<Announcement> {
        let top = self.items.iter().map(|q| q.priority).max()?;
        if let Some((_, current)) = self.playing
            && !(top == Priority::Mute && current != Priority::Mute)
        {
            return None;
        }
        let pos = self.items.iter().position(|q| q.priority == top)?;
        let a = self.items.remove(pos);
        self.playing = Some((a.id, a.priority));
        Some(a)
    }

    /// The front end finished (or abandoned) an announcement.
    pub fn done(&mut self, id: u64) {
        if self.playing.is_some_and(|(p, _)| p == id) {
            self.playing = None;
        }
    }

    /// Drop everything, playing included.
    pub fn clear(&mut self) {
        self.items.clear();
        self.playing = None;
    }

    /// The identifier of the announcement that is playing, if any.
    #[must_use]
    pub fn playing_id(&self) -> Option<u64> {
        self.playing.map(|(id, _)| id)
    }

    /// True while the announcement is waiting or playing.
    #[must_use]
    pub fn holds(&self, id: u64) -> bool {
        self.playing.is_some_and(|(p, _)| p == id) || self.items.iter().any(|q| q.id == id)
    }

    /// True while anything plays or waits.
    #[must_use]
    pub fn is_busy(&self) -> bool {
        self.playing.is_some() || !self.items.is_empty()
    }
}

fn draft(
    tone: ToneId,
    phrase_key: &'static str,
    text: String,
    priority: Priority,
    group: SupersedeGroup,
) -> Announcement {
    Announcement {
        id: 0,
        tone,
        phrase_key,
        text,
        priority,
        group,
        untested_notice: false,
    }
}

/// The connected phrase, such as "Vocaster connected. Host muted. Guest live."
fn connected_text(state: &State) -> String {
    let mut s = String::from("Vocaster connected.");
    for mic in Mic::BOTH {
        s.push_str(&format!(" {} {}.", mic_name(mic), state.mute(mic).word()));
    }
    s
}

/// Turn an event into an announcement, applying the settings. `None` when
/// the event is not announced or nothing would be played or spoken.
#[must_use]
pub fn announcement_for(event: Event, settings: &Settings, state: &State) -> Option<Announcement> {
    use SupersedeGroup as G;
    let a = match event {
        Event::Mute { .. } if !settings.announce_mute => return None,
        Event::Selected(_) if !settings.announce_selection => return None,
        Event::Connected | Event::Disconnected | Event::Busy if !settings.announce_connection => {
            return None;
        }
        Event::Mute { mic, view } => {
            let (tone, key) = match view {
                MuteView::Muted => (ToneId::Muted, "mute"),
                MuteView::Live => (ToneId::Unmuted, "live"),
                MuteView::Unknown => (ToneId::None, "unknown"),
            };
            draft(
                tone,
                phrase_key(key, mic),
                format!("{} {}.", mic_name(mic), view.word()),
                Priority::Mute,
                G::Mute(mic),
            )
        }
        Event::Gain { mic, db } if settings.gain_wanted(mic) => draft(
            if mic == Mic::Host {
                ToneId::GainHost
            } else {
                ToneId::GainGuest
            },
            phrase_key("gain", mic),
            format!("{} gain {db} decibels.", mic_name(mic)),
            Priority::Normal,
            G::Gain(mic),
        ),
        Event::Selected(mic) => draft(
            if mic == Mic::Host {
                ToneId::SelectedHost
            } else {
                ToneId::SelectedGuest
            },
            phrase_key("selected", mic),
            format!("{} selected.", mic_name(mic)),
            Priority::Normal,
            G::Selection,
        ),
        Event::Enhance { mic, on } if settings.announce_enhance => draft(
            if on {
                ToneId::EnhanceOn
            } else {
                ToneId::EnhanceOff
            },
            phrase_key(if on { "enhance_on" } else { "enhance_off" }, mic),
            format!(
                "{} Enhance is {}.",
                mic_name(mic),
                if on { "on" } else { "off" }
            ),
            Priority::Normal,
            G::Enhance(mic),
        ),
        Event::Phantom { mic, on } if settings.announce_phantom => draft(
            ToneId::None,
            phrase_key(if on { "phantom_on" } else { "phantom_off" }, mic),
            format!(
                "{} 48 volt phantom power is {}.",
                mic_name(mic),
                if on { "on" } else { "off" }
            ),
            Priority::Normal,
            G::None,
        ),
        Event::AutoGainStarted(mic) if settings.announce_autogain => draft(
            ToneId::AutoGainStart,
            phrase_key("autogain_start", mic),
            format!("{} Auto Gain started.", mic_name(mic)),
            Priority::Normal,
            G::None,
        ),
        // Interim wording until the result values are verified on hardware.
        Event::AutoGainFinished(mic) if settings.announce_autogain => draft(
            ToneId::AutoGainResult,
            phrase_key("autogain_done", mic),
            format!("{} Auto Gain finished.", mic_name(mic)),
            Priority::Normal,
            G::None,
        ),
        Event::BluetoothPower(on) if settings.announce_bluetooth => draft(
            ToneId::None,
            if on { "bluetooth_on" } else { "bluetooth_off" },
            format!("Bluetooth power {}.", if on { "on" } else { "off" }),
            Priority::Normal,
            G::None,
        ),
        Event::BluetoothVolume(v) if settings.announce_bluetooth => draft(
            ToneId::None,
            "bluetooth_volume",
            format!("Bluetooth volume {v} of 30."),
            Priority::Normal,
            G::None,
        ),
        Event::Connected => draft(
            ToneId::Connected,
            "connected",
            connected_text(state),
            Priority::Status,
            G::Connection,
        ),
        Event::Disconnected => draft(
            ToneId::Disconnected,
            "disconnected",
            "Vocaster disconnected. Microphone state unknown.".into(),
            Priority::Status,
            G::Connection,
        ),
        Event::Busy => draft(
            ToneId::None,
            "hub_busy",
            "Vocaster Hub is using the device. Trying again.".into(),
            Priority::Status,
            G::Connection,
        ),
        Event::ReaderRestarted => draft(
            ToneId::None,
            "reader_restarted",
            "Reader restarted.".into(),
            Priority::Status,
            G::Connection,
        ),
        Event::OutputResumed => draft(
            ToneId::OutputResumed,
            "output_resumed",
            "Announcements resumed.".into(),
            Priority::Status,
            G::Connection,
        ),
        // Output lost cannot be played on the lost output. It is shown in
        // the status text only.
        Event::OutputLost => return None,
        _ => return None,
    };
    apply_output_settings(a, settings)
}

/// The untested-firmware notice as an announcement.
#[must_use]
pub fn notice_announcement(text: String, settings: &Settings) -> Option<Announcement> {
    let mut a = draft(
        ToneId::None,
        "untested_firmware",
        text,
        Priority::Status,
        SupersedeGroup::None,
    );
    a.untested_notice = true;
    apply_output_settings(a, settings)
}

/// A spoken line the user asked for (status on demand, test announcement).
/// It ignores the speech and tone settings: the user asked for it.
#[must_use]
pub fn requested_announcement(tone: ToneId, text: String) -> Announcement {
    draft(tone, "", text, Priority::Status, SupersedeGroup::None)
}

/// A tone-only reminder. The spoken variant is off, so there is no phrase.
#[must_use]
pub fn reminder_announcement(mic: Mic, settings: &Settings) -> Option<Announcement> {
    apply_output_settings(
        draft(
            ToneId::Reminder,
            "",
            String::new(),
            Priority::Reminder,
            SupersedeGroup::Reminder(mic),
        ),
        settings,
    )
}

fn apply_output_settings(mut a: Announcement, settings: &Settings) -> Option<Announcement> {
    if !settings.tones {
        a.tone = ToneId::None;
    }
    if !settings.speech && !a.untested_notice {
        a.phrase_key = "";
        a.text.clear();
    }
    (a.tone != ToneId::None || !a.phrase_key.is_empty() || !a.text.is_empty()).then_some(a)
}

fn phrase_key(base: &'static str, mic: Mic) -> &'static str {
    // Static strings only, so the key can be a plain &'static str.
    match (base, mic) {
        ("mute", Mic::Host) => "mute.host",
        ("mute", Mic::Guest) => "mute.guest",
        ("live", Mic::Host) => "live.host",
        ("live", Mic::Guest) => "live.guest",
        ("unknown", Mic::Host) => "unknown.host",
        ("unknown", Mic::Guest) => "unknown.guest",
        ("gain", Mic::Host) => "gain.host",
        ("gain", Mic::Guest) => "gain.guest",
        ("selected", Mic::Host) => "selected.host",
        ("selected", Mic::Guest) => "selected.guest",
        ("enhance_on", Mic::Host) => "enhance_on.host",
        ("enhance_on", Mic::Guest) => "enhance_on.guest",
        ("enhance_off", Mic::Host) => "enhance_off.host",
        ("enhance_off", Mic::Guest) => "enhance_off.guest",
        ("phantom_on", Mic::Host) => "phantom_on.host",
        ("phantom_on", Mic::Guest) => "phantom_on.guest",
        ("phantom_off", Mic::Host) => "phantom_off.host",
        ("phantom_off", Mic::Guest) => "phantom_off.guest",
        ("autogain_start", Mic::Host) => "autogain_start.host",
        ("autogain_start", Mic::Guest) => "autogain_start.guest",
        ("autogain_done", Mic::Host) => "autogain_done.host",
        ("autogain_done", Mic::Guest) => "autogain_done.guest",
        _ => "",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mute(mic: Mic, view: MuteView) -> Announcement {
        announcement_for(
            Event::Mute { mic, view },
            &Settings::default(),
            &State::DISCONNECTED,
        )
        .unwrap()
    }

    #[test]
    fn rapid_mute_toggles_collapse_to_the_last() {
        let mut q = Queue::default();
        for i in 0..10 {
            q.push(mute(
                Mic::Host,
                if i % 2 == 0 {
                    MuteView::Muted
                } else {
                    MuteView::Live
                },
            ));
        }
        let a = q.take().unwrap();
        assert_eq!(a.tone, ToneId::Unmuted);
        assert!(q.take().is_none());
    }

    #[test]
    fn mute_interrupts_non_mute_but_not_mute() {
        let s = Settings::default();
        let mut q = Queue::default();
        q.push(
            announcement_for(
                Event::Gain {
                    mic: Mic::Host,
                    db: 5,
                },
                &s,
                &State::DISCONNECTED,
            )
            .unwrap(),
        );
        let gain = q.take().unwrap();
        q.push(mute(Mic::Guest, MuteView::Muted));
        let m = q.take().unwrap();
        assert_eq!(m.priority, Priority::Mute);
        q.done(gain.id);
        q.push(mute(Mic::Host, MuteView::Muted));
        assert!(q.take().is_none(), "mute waits for a playing mute");
        q.done(m.id);
        assert!(q.take().is_some());
    }

    #[test]
    fn nothing_to_play_is_dropped() {
        let s = Settings {
            tones: false,
            speech: false,
            ..Settings::default()
        };
        assert!(
            announcement_for(
                Event::Mute {
                    mic: Mic::Host,
                    view: MuteView::Muted
                },
                &s,
                &State::DISCONNECTED
            )
            .is_none()
        );
    }

    #[test]
    fn queue_is_bounded() {
        let mut q = Queue::default();
        let s = Settings::default();
        for _ in 0..100 {
            q.push(
                announcement_for(Event::AutoGainStarted(Mic::Host), &s, &State::DISCONNECTED)
                    .unwrap(),
            );
        }
        assert!(q.items.len() <= MAX_QUEUED);
    }

    #[test]
    fn phrase_keys_are_never_empty_for_spoken_events() {
        let s = Settings::default();
        for mic in Mic::BOTH {
            for e in [
                Event::Gain { mic, db: 1 },
                Event::Selected(mic),
                Event::Enhance { mic, on: true },
                Event::Enhance { mic, on: false },
                Event::Phantom { mic, on: true },
                Event::Phantom { mic, on: false },
                Event::AutoGainStarted(mic),
                Event::AutoGainFinished(mic),
                Event::Mute {
                    mic,
                    view: MuteView::Unknown,
                },
            ] {
                let a = announcement_for(e, &s, &State::DISCONNECTED).unwrap();
                assert!(!a.phrase_key.is_empty(), "{e:?}");
            }
        }
    }

    /// The Mac front end renders these exact texts ahead of time and finds
    /// them by text (macos/Sources/PhraseCache.swift, PhraseCatalog). If a
    /// wording here changes, change the catalog and its Swift test too.
    #[test]
    fn texts_match_the_front_end_phrase_catalog() {
        let s = Settings::default();
        let st = State::DISCONNECTED;
        let text = |e| announcement_for(e, &s, &st).unwrap().text;
        assert_eq!(
            text(Event::Mute {
                mic: Mic::Host,
                view: MuteView::Muted
            }),
            "Host muted."
        );
        assert_eq!(
            text(Event::Mute {
                mic: Mic::Guest,
                view: MuteView::Live
            }),
            "Guest live."
        );
        assert_eq!(
            text(Event::Gain {
                mic: Mic::Host,
                db: 24
            }),
            "Host gain 24 decibels."
        );
        assert_eq!(text(Event::Selected(Mic::Guest)), "Guest selected.");
        assert_eq!(
            text(Event::Enhance {
                mic: Mic::Host,
                on: true
            }),
            "Host Enhance is on."
        );
        assert_eq!(
            text(Event::AutoGainStarted(Mic::Guest)),
            "Guest Auto Gain started."
        );
        assert_eq!(
            text(Event::AutoGainFinished(Mic::Host)),
            "Host Auto Gain finished."
        );
        assert_eq!(text(Event::ReaderRestarted), "Reader restarted.");
        assert_eq!(text(Event::OutputResumed), "Announcements resumed.");
        assert_eq!(
            text(Event::Disconnected),
            "Vocaster disconnected. Microphone state unknown."
        );
        assert_eq!(
            text(Event::Busy),
            "Vocaster Hub is using the device. Trying again."
        );
        assert_eq!(
            text(Event::Connected),
            "Vocaster connected. Host state unknown. Guest state unknown."
        );
    }
}
