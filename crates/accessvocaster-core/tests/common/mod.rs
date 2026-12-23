//! Shared helpers: a core on a manual clock and simulated snapshots.
#![allow(dead_code)]

use accessvocaster_core::{
    Announcement, Core, FaultCode, ManualClock, ReaderMessage, Settings, ToneId,
};
use vocaster_protocol::{Field, FirmwareId, Mic, Snapshot};

pub struct Rig {
    pub core: Core,
    pub clock: ManualClock,
}

impl Rig {
    pub fn new() -> Self {
        Self::with_settings(Settings::default())
    }

    pub fn with_settings(settings: Settings) -> Self {
        let clock = ManualClock::new();
        Self {
            core: Core::new(Box::new(clock.clone()), settings),
            clock,
        }
    }

    /// Move the clock to `ms` the way a live reader would: a heartbeat
    /// every second, timers run after each step.
    pub fn at(&mut self, ms: u64) {
        let mut t = accessvocaster_core::Clock::now_ms(&self.clock);
        while t < ms {
            t = (t + 1_000).min(ms);
            self.clock.set(t);
            self.core.on_reader_message(ReaderMessage::Heartbeat);
            self.core.tick();
        }
    }

    /// Move the clock to `ms` with a silent reader, then run timers.
    pub fn silent_at(&mut self, ms: u64) {
        self.clock.set(ms);
        self.core.tick();
    }

    pub fn send(&mut self, snapshot: Snapshot) {
        self.send_fw("1769", true, snapshot);
    }

    pub fn send_fw(&mut self, firmware: &str, tested: bool, snapshot: Snapshot) {
        self.core.on_reader_message(ReaderMessage::Snapshot {
            firmware: FirmwareId::parse(firmware.as_bytes()).unwrap(),
            tested,
            snapshot,
        });
    }

    pub fn fault(&mut self, code: FaultCode) {
        self.core.on_reader_message(ReaderMessage::Fault(code));
    }

    /// Take every announcement that is ready, finishing each at once.
    pub fn drain(&mut self) -> Vec<Announcement> {
        let mut out = Vec::new();
        while let Some(a) = self.core.next_announcement() {
            self.core.announcement_done(a.id);
            out.push(a);
        }
        out
    }

    pub fn texts(&mut self) -> Vec<String> {
        self.drain().into_iter().map(|a| a.text).collect()
    }
}

pub fn snap(mute: [bool; 2], gain: [u8; 2]) -> Snapshot {
    let mut s = Snapshot::UNKNOWN;
    for mic in Mic::BOTH {
        let m = &mut s.mics[mic.index()];
        m.mute = Field::Known(mute[mic.index()]);
        m.gain_db = Field::Known(gain[mic.index()]);
        m.enhance = Field::Known(false);
        m.phantom = Field::Known(false);
        m.auto_gain_active = Field::Known(false);
        m.auto_gain_result = Field::Known(false);
    }
    s.selection = Field::Known(Mic::Host);
    s
}

pub fn tone_of(a: &Announcement) -> ToneId {
    a.tone
}

pub fn reminder_settings(host: bool, guest: bool, seconds: u32) -> Settings {
    Settings {
        reminder: [host, guest],
        reminder_seconds: seconds,
        ..Settings::default()
    }
}
