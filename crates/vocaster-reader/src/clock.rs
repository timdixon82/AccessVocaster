//! Time for the reader: a monotonic clock and a sleep.

use std::time::{Duration, Instant};

/// Monotonic milliseconds and a sleep. Simulated runs use virtual time.
pub trait Clock {
    /// Milliseconds since an arbitrary fixed start. Never goes backwards.
    fn now_ms(&self) -> u64;
    /// Wait this long.
    fn sleep_ms(&mut self, ms: u64);
}

/// The real clock.
pub struct SystemClock(Instant);

impl SystemClock {
    /// A clock that starts at zero now.
    #[must_use]
    pub fn new() -> Self {
        Self(Instant::now())
    }
}

impl Default for SystemClock {
    fn default() -> Self {
        Self::new()
    }
}

impl Clock for SystemClock {
    fn now_ms(&self) -> u64 {
        u64::try_from(self.0.elapsed().as_millis()).unwrap_or(u64::MAX)
    }

    fn sleep_ms(&mut self, ms: u64) {
        std::thread::sleep(Duration::from_millis(ms));
    }
}

/// The virtual clock of a simulated transport.
#[cfg(feature = "sim")]
pub struct SimClock(pub vocaster_transport::sim::SimHandle);

#[cfg(feature = "sim")]
impl Clock for SimClock {
    fn now_ms(&self) -> u64 {
        self.0.now_ms()
    }

    fn sleep_ms(&mut self, ms: u64) {
        self.0.advance(ms);
    }
}
