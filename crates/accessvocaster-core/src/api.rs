//! The core API the front ends use. Plain Rust types; the C binding in
//! step 5 wraps exactly these.

use crate::clock::Clock;
use crate::events::{Event, diff};
use crate::notice::{self, Notices};
use crate::policy::{
    Announcement, Queue, ToneId, announcement_for, notice_announcement, reminder_announcement,
    requested_announcement,
};
use crate::reminder::Reminders;
use crate::settings::{GAIN_SETTLE_MS, Settings, SettingsError};
use crate::state::{Link, MuteView, State, mic_name};
use vocaster_protocol::{Field, FirmwareId, Mic, Snapshot};

/// The reader sends a heartbeat at least every second. After this long
/// with nothing, the state is treated as unknown.
const WATCHDOG_MS: u64 = 3_000;

/// Longest an announcement may play before the core counts it as dropped.
const PLAY_LIMIT_MS: u64 = 30_000;

/// The Vocaster Hub conflict text is spoken once, then at most this often.
const BUSY_REPEAT_MS: u64 = 300_000;

/// Fault codes the reader reports.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FaultCode {
    /// No Vocaster found.
    NotFound,
    /// Another program holds the control interface.
    Busy,
    /// Untested firmware. A notice, not a stop; carried by snapshots.
    Untested,
    /// A reply failed validation.
    InvalidReply,
    /// A transfer failed.
    TransferError,
    /// A transfer timed out.
    Timeout,
}

/// One message from the reader. The reader's own timestamp is ignored: all
/// timing uses the injected clock.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ReaderMessage {
    /// Validated state.
    Snapshot {
        /// Bounded firmware identity.
        firmware: FirmwareId,
        /// The fields.
        snapshot: Snapshot,
    },
    /// A fault.
    Fault(FaultCode),
    /// The reader is alive.
    Heartbeat,
}

/// State of the chosen output, reported by the front end.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OutputState {
    /// The output is present.
    Available,
    /// The output is gone.
    Lost,
    /// The user chose an output (the first one, or a different one). Output
    /// is on, and nothing is announced: "Announcements resumed" is for an
    /// output that came back, not for a choice.
    Chosen,
}

/// What a front end needs to show the state, without any text.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatusView {
    /// Whether a device is being read.
    pub link: Link,
    /// Another program holds the control interface.
    pub busy: bool,
    /// Mute of Host then Guest.
    pub mute: [MuteView; 2],
    /// Gain of Host then Guest in decibels, when known.
    pub gain_db: [Option<u8>; 2],
    /// Which microphone the front-panel dial controls, when known.
    pub selection: Option<Mic>,
    /// The chosen output is present.
    pub output_ok: bool,
    /// The computer is asleep.
    pub asleep: bool,
    /// The user chose "silence for now".
    pub silenced: bool,
    /// The firmware in use, when it is untested.
    pub untested_firmware: Option<String>,
}

/// The core.
pub struct Core {
    clock: Box<dyn Clock>,
    settings: Settings,
    state: State,
    notices: Notices,
    queue: Queue,
    reminders: Reminders,
    pending_gain: [Option<(u8, u64)>; 2],
    pending_bt_volume: Option<(u8, u64)>,
    output_ok: bool,
    /// The announcement taken by the front end and when it was taken.
    playing_since: Option<(u64, u64)>,
    asleep: bool,
    /// The user chose "silence for now".
    silenced: bool,
    silent: bool,
    last_message_ms: Option<u64>,
    last_busy_spoken_ms: Option<u64>,
}

impl Core {
    /// A core with a clock and settings.
    #[must_use]
    pub fn new(clock: Box<dyn Clock>, settings: Settings) -> Self {
        let mut notices = Notices::default();
        notices.load(&settings.notified_firmware);
        Self {
            clock,
            settings,
            state: State::DISCONNECTED,
            notices,
            queue: Queue::default(),
            reminders: Reminders::default(),
            pending_gain: [None; 2],
            pending_bt_volume: None,
            output_ok: true,
            playing_since: None,
            asleep: false,
            silenced: false,
            silent: false,
            last_message_ms: None,
            last_busy_spoken_ms: None,
        }
    }

    /// Feed one reader message.
    pub fn on_reader_message(&mut self, msg: ReaderMessage) {
        let now = self.clock.now_ms();
        self.last_message_ms = Some(now);
        if self.silent {
            self.silent = false;
            self.raise(Event::ReaderRestarted);
        }
        let prev = self.state;
        let next = match msg {
            ReaderMessage::Heartbeat | ReaderMessage::Fault(FaultCode::Untested) => prev,
            ReaderMessage::Snapshot { firmware, snapshot } => {
                // The core derives "tested" itself from the identity and
                // never trusts a flag from the reader.
                self.notices.observe(&firmware);
                let next = State {
                    link: Link::Connected,
                    snapshot,
                    busy: false,
                };
                self.apply(next);
                self.queue_notice_if_due();
                return;
            }
            ReaderMessage::Fault(FaultCode::NotFound) => State::DISCONNECTED,
            ReaderMessage::Fault(FaultCode::Busy) => State {
                busy: true,
                ..State::DISCONNECTED
            },
            ReaderMessage::Fault(
                FaultCode::InvalidReply | FaultCode::TransferError | FaultCode::Timeout,
            ) => State {
                link: prev.link,
                snapshot: Snapshot::UNKNOWN,
                busy: false,
            },
        };
        self.apply(next);
    }

    /// The chosen output changed.
    pub fn on_output_state(&mut self, output: OutputState) {
        match output {
            OutputState::Lost if self.output_ok => {
                self.output_ok = false;
                self.queue.clear();
                self.notices.dropped();
                self.pending_gain = [None; 2];
                self.pending_bt_volume = None;
                self.sync_reminders();
            }
            OutputState::Available if !self.output_ok => {
                self.output_ok = true;
                self.raise(Event::OutputResumed);
                self.sync_reminders();
            }
            OutputState::Chosen => {
                // A choice replaces whatever was queued for the old output.
                self.queue.clear();
                self.notices.dropped();
                self.output_ok = true;
                self.sync_reminders();
            }
            _ => {}
        }
    }

    /// The computer is going to sleep. Reminders and queued items stop.
    pub fn on_sleep(&mut self) {
        self.asleep = true;
        self.queue.clear();
        self.notices.dropped();
        self.pending_gain = [None; 2];
        self.pending_bt_volume = None;
        self.sync_reminders();
    }

    /// The computer woke. Only changes seen after this are announced.
    pub fn on_wake(&mut self) {
        self.asleep = false;
        self.last_message_ms = Some(self.clock.now_ms());
        self.silent = false;
        self.sync_reminders();
    }

    /// Run timers: reader watchdog, gain settle and reminders.
    pub fn tick(&mut self) {
        let now = self.clock.now_ms();
        if let Some(last) = self.last_message_ms
            && !self.asleep
            && !self.silent
            && now.saturating_sub(last) > WATCHDOG_MS
        {
            self.silent = true;
            let unknown = State {
                snapshot: Snapshot::UNKNOWN,
                ..self.state
            };
            self.apply(unknown);
        }
        if self.can_announce() {
            for mic in Mic::BOTH {
                if let Some((db, due)) = self.pending_gain[mic.index()]
                    && now >= due
                {
                    self.pending_gain[mic.index()] = None;
                    self.push_event(Event::Gain { mic, db });
                }
            }
            if let Some((v, due)) = self.pending_bt_volume
                && now >= due
            {
                self.pending_bt_volume = None;
                self.push_event(Event::BluetoothVolume(v));
            }
        }
        // A front end that never reports done (a hung sink, speech that could
        // not be made) must not hold the queue for ever: after the limit the
        // announcement counts as dropped. A notice then stays pending.
        if let Some((id, since)) = self.playing_since
            && now.saturating_sub(since) > PLAY_LIMIT_MS
        {
            self.playing_since = None;
            if self.queue.playing_id() == Some(id) {
                self.queue.done(id);
            }
        }
        if let Some(id) = self.notices.in_flight_id()
            && !self.queue.holds(id)
        {
            // Dropped from the queue without being spoken: still pending.
            self.notices.dropped();
        }
        self.queue_notice_if_due();
        let interval = u64::from(self.settings.reminder_seconds) * 1_000;
        let suspended = self.queue.is_busy();
        for mic in self.reminders.take_due(now, interval, suspended) {
            if let Some(a) = reminder_announcement(mic, &self.settings) {
                self.queue.push(a);
            }
        }
    }

    /// The next announcement to start now, if any. While one plays, only a
    /// mute announcement over a non-mute one is returned: the front end
    /// stops the current playback and starts the returned one.
    pub fn next_announcement(&mut self) -> Option<Announcement> {
        let before = self.queue.playing_id();
        let taken = self.queue.take();
        if let Some(a) = &taken {
            // An interrupted notice was not heard to the end: pending again.
            if before.is_some() && before == self.notices.in_flight_id() {
                self.notices.dropped();
            }
            self.playing_since = Some((a.id, self.clock.now_ms()));
        }
        taken
    }

    /// The front end finished or abandoned an announcement.
    ///
    /// Returns true when this was the untested-firmware notice. The front end
    /// must then store [`Core::settings_json`], so a restart does not repeat
    /// the notice for the same firmware.
    pub fn announcement_done(&mut self, id: u64) -> bool {
        if self.playing_since.is_some_and(|(p, _)| p == id) {
            self.playing_since = None;
        }
        self.queue.done(id);
        let seen = self.notices.done(id);
        if seen {
            self.settings.notified_firmware = self.notices.seen_ids();
        }
        seen
    }

    /// "Silence for now": stop announcements and reminders until cleared.
    pub fn set_silenced(&mut self, silenced: bool) {
        if silenced == self.silenced {
            return;
        }
        self.silenced = silenced;
        if silenced {
            self.queue.clear();
            self.notices.dropped();
            self.pending_gain = [None; 2];
            self.pending_bt_volume = None;
        }
        self.sync_reminders();
    }

    /// Speak the current status on request. Ignores the speech setting.
    pub fn request_status_speech(&mut self) {
        if self.can_announce() {
            let text = self.status_text();
            self.queue.push(requested_announcement(ToneId::None, text));
        }
    }

    /// Queue a test announcement on request.
    pub fn request_test_announcement(&mut self) {
        if self.can_announce() {
            self.queue.push(requested_announcement(
                ToneId::Connected,
                "This is a test announcement.".into(),
            ));
        }
    }

    /// The state for a front end to show.
    #[must_use]
    pub fn status_view(&self) -> StatusView {
        let mic = |m: Mic| match self.state.snapshot.mics[m.index()].gain_db {
            Field::Known(db) => Some(db),
            Field::Unknown => None,
        };
        StatusView {
            link: self.state.link,
            busy: self.state.busy,
            mute: Mic::BOTH.map(|m| self.state.mute(m)),
            gain_db: Mic::BOTH.map(mic),
            selection: match self.state.snapshot.selection {
                Field::Known(m) if self.state.link == Link::Connected => Some(m),
                _ => None,
            },
            output_ok: self.output_ok,
            asleep: self.asleep,
            silenced: self.silenced,
            untested_firmware: self.notices.current_text(),
        }
    }

    /// The supervisor started a new reader after the old one failed. Raises
    /// "Reader restarted" once, and every field is unknown until the new
    /// reader reports. Not called on wake: a normal reconnect is silent.
    pub fn on_reader_restarted(&mut self) {
        self.silent = false;
        self.last_message_ms = Some(self.clock.now_ms());
        let unknown = State {
            snapshot: Snapshot::UNKNOWN,
            ..self.state
        };
        self.apply(unknown);
        self.raise(Event::ReaderRestarted);
    }

    /// Plain text for the menu and the on-demand status command.
    #[must_use]
    pub fn status_text(&self) -> String {
        let mut out = String::new();
        if self.state.link == Link::Disconnected {
            out.push_str(if self.state.busy {
                "Vocaster Hub is using the device. Close Hub to let AccessVocaster read. Microphone state unknown."
            } else {
                "Vocaster not connected. Microphone state unknown."
            });
        } else {
            out.push_str("Vocaster connected.");
            for mic in Mic::BOTH {
                let m = &self.state.snapshot.mics[mic.index()];
                out.push_str(&format!(
                    " {} {}",
                    mic_name(mic),
                    self.state.mute(mic).word()
                ));
                if let Field::Known(db) = m.gain_db {
                    out.push_str(&format!(", gain {db} decibels"));
                }
                out.push('.');
            }
            if let Field::Known(mic) = self.state.snapshot.selection {
                out.push_str(&format!(" {} selected.", mic_name(mic)));
            }
        }
        if let Some(line) = self.notices.status_line() {
            out.push(' ');
            out.push_str(&line);
        }
        if !self.output_ok {
            out.push_str(" Output lost. Announcements stopped.");
        }
        out
    }

    /// The settings as JSON text for the front end to store.
    #[must_use]
    pub fn settings_json(&self) -> String {
        self.settings.to_json()
    }

    /// Apply stored settings text.
    ///
    /// # Errors
    /// [`SettingsError`]; nothing is changed on error.
    pub fn apply_settings_json(&mut self, text: &str) -> Result<(), SettingsError> {
        self.settings = self.settings.with_json(text)?;
        self.notices.load(&self.settings.notified_firmware);
        self.sync_reminders();
        Ok(())
    }

    /// Queue the untested-firmware notice if it is due and can be heard.
    /// It counts as seen only when the front end reports it done.
    fn queue_notice_if_due(&mut self) {
        if !self.can_announce() {
            return;
        }
        let Some(id) = self.notices.due().cloned() else {
            return;
        };
        if let Some(a) = notice_announcement(notice::text(&id), &self.settings) {
            let ann = self.queue.push(a);
            self.notices.queued(ann, id);
        }
    }

    fn can_announce(&self) -> bool {
        self.output_ok && !self.asleep && !self.silenced
    }

    /// Move to a new state and handle the events.
    fn apply(&mut self, next: State) {
        let events = diff(&self.state, &next);
        self.state = next;
        if next.link == Link::Disconnected {
            self.notices.clear_current();
        }
        if next.link == Link::Disconnected {
            // Gain waiting to settle is stale after a disconnect.
            self.pending_gain = [None; 2];
            self.pending_bt_volume = None;
        }
        for e in events {
            self.raise(e);
        }
        self.sync_reminders();
    }

    /// Handle one event: defer settling values, queue the rest.
    fn raise(&mut self, event: Event) {
        if !self.can_announce() {
            return;
        }
        let now = self.clock.now_ms();
        match event {
            Event::Gain { mic, db } => {
                if self.settings.gain_wanted(mic) {
                    self.pending_gain[mic.index()] = Some((db, now + GAIN_SETTLE_MS));
                }
            }
            Event::BluetoothVolume(v) => {
                if self.settings.announce_bluetooth {
                    self.pending_bt_volume = Some((v, now + GAIN_SETTLE_MS));
                }
            }
            Event::Busy => {
                let due = self
                    .last_busy_spoken_ms
                    .is_none_or(|t| now.saturating_sub(t) >= BUSY_REPEAT_MS);
                if due {
                    self.last_busy_spoken_ms = Some(now);
                    self.push_event(Event::Busy);
                }
            }
            e => self.push_event(e),
        }
    }

    fn push_event(&mut self, event: Event) {
        if let Some(a) = announcement_for(event, &self.settings, &self.state) {
            self.queue.push(a);
        }
    }

    /// Reminders run only while connected, known muted, output present and
    /// awake. Anything else stops them at once.
    fn sync_reminders(&mut self) {
        let live = self.can_announce() && !self.silent && self.state.link == Link::Connected;
        let wanted = Mic::BOTH.map(|m| {
            live && self.settings.announce_reminder
                && self.settings.reminder[m.index()]
                && self.state.mute(m) == MuteView::Muted
        });
        let interval = u64::from(self.settings.reminder_seconds) * 1_000;
        self.reminders.sync(self.clock.now_ms(), wanted, interval);
    }
}
