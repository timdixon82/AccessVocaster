//! Supervision of the reader process: spawn, watchdog, kill and restart.
//!
//! Plain Rust types with no process code. The front end supplies a
//! [`ReaderLauncher`] that starts the real helper by its absolute path inside
//! the app bundle; tests supply a fake launcher and a virtual clock. The
//! reader never supervises itself.

use crate::api::Core;
use crate::clock::Clock;
use crate::reader_line::parse_reader_line;

/// No heartbeat and no line for this long means the reader is dead.
pub const WATCHDOG_MS: u64 = 3_000;

/// Malformed lines in a row that make the supervisor restart the reader.
pub const MAX_BAD_LINES_IN_A_ROW: u32 = 3;

/// Wait before each restart after consecutive runs that never produced a
/// valid line: first at once, then 1 s, 2 s, then every 5 s.
pub const RESTART_BACKOFF_MS: [u64; 4] = [0, 1_000, 2_000, 5_000];

/// Most events handled in one [`ReaderSupervisor::poll`], so a flood of
/// lines cannot starve the timers.
const MAX_EVENTS_PER_POLL: usize = 256;

/// What a running reader process produced.
#[derive(Debug, PartialEq, Eq)]
pub enum ProcessEvent {
    /// One line from standard output, without the line end.
    Line(Vec<u8>),
    /// The process has exited.
    Exited,
}

/// A running reader process, as the supervisor sees it.
pub trait ReaderProcess {
    /// The next event, or `None` if nothing is waiting. Never blocks.
    fn try_next(&mut self) -> Option<ProcessEvent>;
    /// Kill the process and release its pipe.
    fn kill(&mut self);
}

/// The process could not be started.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LaunchError;

/// Starts a reader. The real one uses an absolute path derived from the main
/// bundle, an empty environment and no PATH lookup.
pub trait ReaderLauncher {
    /// Start a new reader.
    ///
    /// # Errors
    /// [`LaunchError`] when the process could not be started.
    fn launch(&mut self) -> Result<Box<dyn ReaderProcess>, LaunchError>;
}

/// Where the supervisor is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Phase {
    /// Asleep or not started: no reader runs.
    Stopped,
    /// No process; start one at or after this time.
    Waiting(u64),
    /// A reader runs. Time of its last line or its start.
    Running(u64),
}

/// Keeps one reader running and feeds its lines to the core.
pub struct ReaderSupervisor {
    launcher: Box<dyn ReaderLauncher>,
    clock: Box<dyn Clock>,
    process: Option<Box<dyn ReaderProcess>>,
    phase: Phase,
    /// Consecutive runs that ended without one valid line.
    failures: usize,
    bad_in_a_row: u32,
    valid_this_run: bool,
    /// "Reader restarted" is queued once until a valid line arrives again.
    announced: bool,
}

impl ReaderSupervisor {
    /// A supervisor that has not started a reader. Call
    /// [`ReaderSupervisor::start`].
    #[must_use]
    pub fn new(launcher: Box<dyn ReaderLauncher>, clock: Box<dyn Clock>) -> Self {
        Self {
            launcher,
            clock,
            process: None,
            phase: Phase::Stopped,
            failures: 0,
            bad_in_a_row: 0,
            valid_this_run: false,
            announced: false,
        }
    }

    /// Start the first reader (on the next poll).
    pub fn start(&mut self) {
        if self.phase == Phase::Stopped {
            self.phase = Phase::Waiting(self.clock.now_ms());
        }
    }

    /// True while a reader process is running.
    #[must_use]
    pub fn is_running(&self) -> bool {
        self.process.is_some()
    }

    /// The computer is going to sleep: stop the reader and the reminders.
    pub fn on_sleep(&mut self, core: &mut Core) {
        self.stop_process();
        self.phase = Phase::Stopped;
        core.on_sleep();
    }

    /// The computer woke: start a reader. The normal reconnect rules apply,
    /// and the core speaks only if a state changed while asleep.
    pub fn on_wake(&mut self, core: &mut Core) {
        core.on_wake();
        self.failures = 0;
        self.phase = Phase::Waiting(self.clock.now_ms());
    }

    /// Run the supervisor once: start a reader when due, pass lines to the
    /// core, and apply the watchdog. Call it often (every 50 ms or so).
    pub fn poll(&mut self, core: &mut Core) {
        let now = self.clock.now_ms();
        if let Phase::Waiting(at) = self.phase
            && now >= at
        {
            self.launch(now);
        }
        for _ in 0..MAX_EVENTS_PER_POLL {
            let Some(process) = self.process.as_mut() else {
                break;
            };
            match process.try_next() {
                None => break,
                Some(ProcessEvent::Exited) => {
                    self.restart(core, now);
                    break;
                }
                Some(ProcessEvent::Line(line)) => {
                    self.phase = Phase::Running(now);
                    match parse_reader_line(&line) {
                        Ok(msg) => {
                            self.bad_in_a_row = 0;
                            self.valid_this_run = true;
                            self.announced = false;
                            core.on_reader_message(msg);
                        }
                        Err(_) => {
                            self.bad_in_a_row += 1;
                            if self.bad_in_a_row >= MAX_BAD_LINES_IN_A_ROW {
                                self.restart(core, now);
                                break;
                            }
                        }
                    }
                }
            }
        }
        if let Phase::Running(last) = self.phase
            && now.saturating_sub(last) >= WATCHDOG_MS
        {
            self.restart(core, now);
        }
    }

    fn launch(&mut self, now: u64) {
        self.bad_in_a_row = 0;
        self.valid_this_run = false;
        match self.launcher.launch() {
            Ok(p) => {
                self.process = Some(p);
                self.phase = Phase::Running(now);
            }
            Err(LaunchError) => {
                self.failures += 1;
                self.phase = Phase::Waiting(now + self.delay());
            }
        }
    }

    fn delay(&self) -> u64 {
        RESTART_BACKOFF_MS[self.failures.min(RESTART_BACKOFF_MS.len() - 1)]
    }

    fn stop_process(&mut self) {
        if let Some(mut p) = self.process.take() {
            p.kill();
        }
    }

    /// Kill, schedule a new reader and queue "Reader restarted" once.
    fn restart(&mut self, core: &mut Core, now: u64) {
        self.stop_process();
        self.failures = if self.valid_this_run {
            0
        } else {
            self.failures + 1
        };
        self.phase = Phase::Waiting(now + self.delay());
        if !self.announced {
            self.announced = true;
            core.on_reader_restarted();
        }
    }
}
