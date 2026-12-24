//! The reader state machine: searching, opening, initialising, running, busy
//! and fault. One call to [`Reader::step`] does one small unit of work, so a
//! test with a virtual clock can run it deterministically.

use crate::clock::Clock;
use crate::line::{Fault, Line};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;
use vocaster_protocol::{FirmwareId, RegisterId, RegisterReads, Snapshot};
use vocaster_transport::{Device, Transport, TransportError};

/// A group not confirmed to notify is read this often.
pub const POLL_MS: u64 = 25;
/// A line of some kind at least this often.
pub const HEARTBEAT_MS: u64 = 1_000;
/// Wait between searches for a device.
pub const SEARCH_MS: u64 = 1_000;
/// Wait between attempts while another program holds the interface: 1 s,
/// 2 s, 5 s, then every 5 s.
pub const BUSY_BACKOFF_MS: [u64; 3] = [1_000, 2_000, 5_000];
/// Wait between attempts after a failed open or a dropped connection: 1 s,
/// 2 s, 4 s, 8 s, then every 10 s. A device left half-started by an earlier
/// reader gets time to settle, and the reader never stops trying.
pub const FAULT_BACKOFF_MS: [u64; 5] = [1_000, 2_000, 4_000, 8_000, 10_000];
/// Failed replies in a row after which one register is no longer read.
pub const MAX_BAD_REPLIES: u32 = 3;
/// Longest single sleep when idle, so heartbeats stay on time.
const IDLE_SLICE_MS: u64 = 50;

/// Which register a notification bit asks for. Empty: no bit has been
/// confirmed on hardware, so every group is polled every 25 ms
/// (`docs/protocol-facts.md` lists no mapping yet). Bit 0 is "reply ready"
/// and never appears here.
pub const NOTIFICATION_MAP: &[(u32, RegisterId)] = &[];

/// Where the reader is. Opening and initialising last for one call each.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    /// Looking for a device.
    Searching,
    /// Opening and claiming.
    Opening,
    /// Running the session start.
    Initialising,
    /// Reading.
    Running,
    /// Another program holds the interface.
    Busy,
    /// A transfer failed; the claim is released.
    Fault,
}

fn slot(r: RegisterId) -> usize {
    match r {
        RegisterId::Inputs => 0,
        RegisterId::Panel => 1,
        RegisterId::Bluetooth => 2,
    }
}

fn fault_for(e: TransportError) -> Fault {
    match e {
        TransportError::NotFound => Fault::NotFound,
        TransportError::Busy => Fault::Busy,
        TransportError::Timeout => Fault::Timeout,
        TransportError::InvalidReply(_) => Fault::InvalidReply,
        TransportError::Io | TransportError::Refused(_) | TransportError::NotOpen => {
            Fault::TransferError
        }
    }
}

/// The reader.
pub struct Reader<T: Transport, C: Clock> {
    device: Device<T>,
    clock: C,
    map: &'static [(u32, RegisterId)],
    state: State,
    next_try_ms: u64,
    busy_attempts: usize,
    fault_attempts: usize,
    stop: Arc<AtomicBool>,
    firmware: Option<FirmwareId>,
    reads: [Option<Vec<u8>>; 3],
    bad_in_a_row: [u32; 3],
    disabled: [bool; 3],
    last_snapshot: Option<Snapshot>,
    last_poll_ms: u64,
    last_line_ms: u64,
    last_fault: Option<Fault>,
}

impl<T: Transport, C: Clock> Reader<T, C> {
    /// A reader that has not opened anything.
    pub fn new(transport: T, clock: C) -> Self {
        Self::with_map(transport, clock, NOTIFICATION_MAP)
    }

    /// A reader with a notification map. Tests use this to check the
    /// notification path before any bit is confirmed on hardware.
    pub fn with_map(transport: T, clock: C, map: &'static [(u32, RegisterId)]) -> Self {
        Self {
            device: Device::new(transport),
            clock,
            map,
            state: State::Searching,
            next_try_ms: 0,
            busy_attempts: 0,
            fault_attempts: 0,
            stop: Arc::new(AtomicBool::new(false)),
            firmware: None,
            reads: [None, None, None],
            bad_in_a_row: [0; 3],
            disabled: [false; 3],
            last_snapshot: None,
            last_poll_ms: 0,
            last_line_ms: 0,
            last_fault: None,
        }
    }

    /// Share a flag that asks the reader to stop. A signal handler sets it;
    /// the reader finishes the exchange in progress (at most 1 s), then
    /// [`Reader::stopped`] is true and [`Reader::shutdown`] releases the claim.
    pub fn set_stop_flag(&mut self, flag: Arc<AtomicBool>) {
        self.stop = flag;
    }

    /// True once a stop has been asked for.
    pub fn stopped(&self) -> bool {
        self.stop.load(Ordering::Relaxed)
    }

    /// Release the claim and drop the device handle. No command is sent: the
    /// facts page documents no session end.
    pub fn shutdown(&mut self) {
        self.device.close();
    }

    /// Current state.
    pub fn state(&self) -> State {
        self.state
    }

    /// The clock, for the run loop.
    pub fn clock(&self) -> &C {
        &self.clock
    }

    /// The device wrapper, for tests.
    pub fn device(&self) -> &Device<T> {
        &self.device
    }

    /// Do one unit of work and emit any lines it produced.
    pub fn step(&mut self, out: &mut dyn FnMut(Line)) {
        if self.stopped() {
            return;
        }
        let now = self.clock.now_ms();
        match self.state {
            State::Running => self.run_once(now, out),
            State::Searching
            | State::Busy
            | State::Fault
            | State::Opening
            | State::Initialising => {
                if now >= self.next_try_ms {
                    self.try_open(now, out);
                } else {
                    self.heartbeat_if_due(now, out);
                    let until_hb = (self.last_line_ms + HEARTBEAT_MS)
                        .saturating_sub(now)
                        .max(1);
                    let wait = (self.next_try_ms - now).min(IDLE_SLICE_MS).min(until_hb);
                    self.clock.sleep_ms(wait);
                }
            }
        }
    }

    fn emit(&mut self, line: Line, out: &mut dyn FnMut(Line)) {
        self.last_line_ms = self.clock.now_ms();
        out(line);
    }

    /// A fault line, once per run of the same fault.
    fn emit_fault(&mut self, code: Fault, out: &mut dyn FnMut(Line)) {
        if self.last_fault != Some(code) {
            self.last_fault = Some(code);
            let t = self.clock.now_ms();
            self.emit(Line::Fault { t, code }, out);
        }
    }

    fn heartbeat_if_due(&mut self, now: u64, out: &mut dyn FnMut(Line)) {
        if now.saturating_sub(self.last_line_ms) >= HEARTBEAT_MS {
            self.emit(Line::Heartbeat { t: now }, out);
        }
    }

    fn try_open(&mut self, now: u64, out: &mut dyn FnMut(Line)) {
        self.state = State::Opening;
        // The device layer runs the session start inside open().
        self.state = State::Initialising;
        match self.device.open() {
            Ok(id) => {
                self.firmware = Some(id);
                self.reads = [None, None, None];
                self.bad_in_a_row = [0; 3];
                self.disabled = [false; 3];
                self.last_snapshot = None;
                self.busy_attempts = 0;
                self.fault_attempts = 0;
                self.last_fault = None;
                self.last_poll_ms = now.saturating_sub(POLL_MS);
                self.state = State::Running;
            }
            Err(TransportError::Busy) => {
                self.state = State::Busy;
                let wait = BUSY_BACKOFF_MS[self.busy_attempts.min(BUSY_BACKOFF_MS.len() - 1)];
                self.busy_attempts += 1;
                self.next_try_ms = self.clock.now_ms() + wait;
                self.emit_fault(Fault::Busy, out);
            }
            Err(e) => {
                self.drop_and_wait(e, out);
            }
        }
    }

    /// Any transfer error: release the claim and go back to searching.
    fn fail(&mut self, e: TransportError, out: &mut dyn FnMut(Line)) {
        self.device.close();
        self.drop_and_wait(e, out);
    }

    /// Schedule the next attempt. A missing device is looked for every
    /// second; any other failure backs off, so a stuck device is retried
    /// with a fresh claim and a fresh session start, for as long as it takes.
    fn drop_and_wait(&mut self, e: TransportError, out: &mut dyn FnMut(Line)) {
        let wait = if e == TransportError::NotFound {
            self.state = State::Searching;
            SEARCH_MS
        } else {
            self.state = State::Fault;
            let w = FAULT_BACKOFF_MS[self.fault_attempts.min(FAULT_BACKOFF_MS.len() - 1)];
            self.fault_attempts += 1;
            w
        };
        self.next_try_ms = self.clock.now_ms() + wait;
        self.emit_fault(fault_for(e), out);
    }

    fn run_once(&mut self, now: u64, out: &mut dyn FnMut(Line)) {
        let due = self.last_poll_ms + POLL_MS;
        if now >= due {
            self.last_poll_ms = now;
            for r in RegisterId::ALL {
                if self.stopped() {
                    return;
                }
                if !self.read_group(r, out) {
                    return;
                }
            }
            self.emit_snapshot(out);
        } else {
            match self
                .device
                .wait_notification(Duration::from_millis(due - now))
            {
                Ok(Some(bits)) => {
                    let mapped: Vec<RegisterId> = self
                        .map
                        .iter()
                        .filter(|(bit, _)| bits & bit != 0)
                        .map(|(_, r)| *r)
                        .collect();
                    for r in mapped {
                        if !self.read_group(r, out) {
                            return;
                        }
                    }
                    self.emit_snapshot(out);
                }
                Ok(None) => {}
                Err(e) => {
                    self.fail(e, out);
                    return;
                }
            }
        }
        let now = self.clock.now_ms();
        self.heartbeat_if_due(now, out);
    }

    /// Read one register. False means the connection was dropped.
    fn read_group(&mut self, r: RegisterId, out: &mut dyn FnMut(Line)) -> bool {
        let i = slot(r);
        if self.disabled[i] {
            return true;
        }
        match self.device.read_register(r) {
            Ok(data) => {
                self.bad_in_a_row[i] = 0;
                self.reads[i] = Some(data);
                true
            }
            Err(TransportError::InvalidReply(_)) => {
                // Dropped, never announced: the group becomes unknown. Three
                // in a row stop reads of this register.
                self.reads[i] = None;
                self.bad_in_a_row[i] += 1;
                if self.bad_in_a_row[i] >= MAX_BAD_REPLIES {
                    self.disabled[i] = true;
                    // One fault line for the run, so a screen reader user
                    // hears that part of the readout has stopped.
                    self.emit_fault(Fault::InvalidReply, out);
                }
                true
            }
            Err(e) => {
                self.fail(e, out);
                false
            }
        }
    }

    fn emit_snapshot(&mut self, out: &mut dyn FnMut(Line)) {
        let Some(firmware) = self.firmware.clone() else {
            return;
        };
        let reads = RegisterReads {
            inputs: self.reads[0].as_deref(),
            panel: self.reads[1].as_deref(),
            bluetooth: self.reads[2].as_deref(),
        };
        let snapshot = Snapshot::parse(&firmware, &reads);
        if self.last_snapshot != Some(snapshot) {
            self.last_snapshot = Some(snapshot);
            // Stamped when the read completed.
            let t = self.clock.now_ms();
            self.emit(
                Line::Snapshot {
                    t,
                    firmware,
                    snapshot,
                },
                out,
            );
        }
    }
}
