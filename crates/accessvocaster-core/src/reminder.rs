//! Mute-reminder schedule, per microphone.

use vocaster_protocol::Mic;

/// When each microphone's next reminder is due.
#[derive(Debug, Default)]
pub struct Reminders {
    due: [Option<u64>; 2],
}

impl Reminders {
    /// Start reminders for microphones that are wanted and not running;
    /// stop those that are not wanted. A running reminder keeps its time.
    pub fn sync(&mut self, now: u64, wanted: [bool; 2], interval_ms: u64) {
        for (due, want) in self.due.iter_mut().zip(wanted) {
            *due = match (*due, want) {
                (_, false) => None,
                (None, true) => Some(now + interval_ms),
                (running, true) => running,
            };
        }
    }

    /// Microphones whose reminder is due. Each is rescheduled one interval
    /// ahead. When `suspended` (something is playing) the reminder is
    /// skipped and tries again next interval.
    pub fn take_due(&mut self, now: u64, interval_ms: u64, suspended: bool) -> Vec<Mic> {
        let mut out = Vec::new();
        for mic in Mic::BOTH {
            let slot = &mut self.due[mic.index()];
            if slot.is_some_and(|d| now >= d) {
                *slot = Some(now + interval_ms);
                if !suspended {
                    out.push(mic);
                }
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn due_after_interval_and_repeats() {
        let mut r = Reminders::default();
        r.sync(0, [true, false], 15_000);
        assert!(r.take_due(14_999, 15_000, false).is_empty());
        assert_eq!(r.take_due(15_000, 15_000, false), vec![Mic::Host]);
        assert!(r.take_due(29_999, 15_000, false).is_empty());
        assert_eq!(r.take_due(30_000, 15_000, false), vec![Mic::Host]);
    }

    #[test]
    fn suspended_skips_then_resumes_next_interval() {
        let mut r = Reminders::default();
        r.sync(0, [true, true], 10_000);
        assert!(r.take_due(10_000, 10_000, true).is_empty());
        assert_eq!(
            r.take_due(20_000, 10_000, false),
            vec![Mic::Host, Mic::Guest]
        );
    }

    #[test]
    fn stopping_clears_and_restart_begins_a_new_interval() {
        let mut r = Reminders::default();
        r.sync(0, [true, false], 10_000);
        r.sync(5_000, [false, false], 10_000);
        assert!(r.take_due(1_000_000, 10_000, false).is_empty());
        r.sync(8_000, [true, false], 10_000);
        assert!(r.take_due(17_999, 10_000, false).is_empty());
        assert_eq!(r.take_due(18_000, 10_000, false), vec![Mic::Host]);
    }
}
