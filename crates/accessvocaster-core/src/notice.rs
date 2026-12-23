//! The untested-firmware notice: once per firmware identity.

use vocaster_protocol::FirmwareId;

/// Most identities remembered. A device has one firmware, so this is a
/// safety bound, not a limit anyone should reach.
const MAX_SEEN: usize = 32;

/// Which untested firmware identities have been announced. Holds bounded
/// identity text only.
///
/// A notice counts as seen only after the front end reports it spoken. A
/// notice that was queued but lost (sleep, output loss) stays pending.
#[derive(Debug, Default)]
pub struct Notices {
    seen: Vec<FirmwareId>,
    current: Option<FirmwareId>,
    /// The announcement id of a notice that is queued or playing.
    in_flight: Option<(u64, FirmwareId)>,
}

impl Notices {
    /// Record the firmware now in use.
    pub fn observe(&mut self, id: &FirmwareId) {
        self.current = (!id.is_tested()).then(|| id.clone());
    }

    /// The firmware whose notice is due now: untested, not yet spoken and
    /// not already queued.
    #[must_use]
    pub fn due(&self) -> Option<&FirmwareId> {
        let id = self.current.as_ref()?;
        (self.in_flight.is_none() && !self.seen.contains(id)).then_some(id)
    }

    /// The notice for `id` is queued as announcement `announcement`.
    pub fn queued(&mut self, announcement: u64, id: FirmwareId) {
        self.in_flight = Some((announcement, id));
    }

    /// The front end reports an announcement finished. Marks the notice
    /// seen when it was the notice.
    /// Returns true when it was the notice, so the front end must store the
    /// new list.
    pub fn done(&mut self, announcement: u64) -> bool {
        if self
            .in_flight
            .as_ref()
            .is_some_and(|(a, _)| *a == announcement)
            && let Some((_, id)) = self.in_flight.take()
        {
            if self.seen.len() >= MAX_SEEN {
                self.seen.remove(0);
            }
            self.seen.push(id);
            return true;
        }
        false
    }

    /// The identities already announced, as stored text.
    #[must_use]
    pub fn seen_ids(&self) -> Vec<String> {
        self.seen.iter().map(|i| i.as_str().to_owned()).collect()
    }

    /// Replace the announced list with stored text. Bad entries are skipped.
    pub fn load(&mut self, ids: &[String]) {
        self.seen = ids
            .iter()
            .filter_map(|i| FirmwareId::parse(i.as_bytes()).ok())
            .take(MAX_SEEN)
            .collect();
    }

    /// The announcement id of the notice that is queued or playing.
    #[must_use]
    pub fn in_flight_id(&self) -> Option<u64> {
        self.in_flight.as_ref().map(|(a, _)| *a)
    }

    /// The queue was emptied without speaking: the notice is pending again.
    pub fn dropped(&mut self) {
        self.in_flight = None;
    }

    /// Forget the current firmware (device gone).
    pub fn clear_current(&mut self) {
        self.current = None;
    }

    /// The untested firmware now in use, as text.
    #[must_use]
    pub fn current_text(&self) -> Option<String> {
        self.current.as_ref().map(|i| i.as_str().to_owned())
    }

    /// The notice text for the firmware now in use, for the status text.
    #[must_use]
    pub fn status_line(&self) -> Option<String> {
        self.current.as_ref().map(text)
    }
}

/// The notice wording. Names the firmware.
#[must_use]
pub fn text(id: &FirmwareId) -> String {
    format!("Untested firmware {id}. Only confirmed controls are announced.")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(t: &str) -> FirmwareId {
        FirmwareId::parse(t.as_bytes()).unwrap()
    }

    #[test]
    fn seen_only_after_spoken_and_again_for_a_different_one() {
        let mut n = Notices::default();
        n.observe(&id("1770"));
        assert_eq!(n.due(), Some(&id("1770")));
        n.queued(1, id("1770"));
        assert_eq!(n.due(), None, "already queued");
        assert!(n.done(1));
        assert_eq!(n.seen_ids(), vec!["1770".to_owned()]);
        assert_eq!(n.due(), None, "spoken");
        n.observe(&id("1771"));
        assert!(n.due().is_some());
        n.observe(&id("1769"));
        assert_eq!(n.due(), None);
        assert_eq!(n.status_line(), None);
    }

    #[test]
    fn a_dropped_notice_stays_pending() {
        let mut n = Notices::default();
        n.observe(&id("1770"));
        n.queued(1, id("1770"));
        n.dropped();
        assert_eq!(n.due(), Some(&id("1770")));
        n.queued(2, id("1770"));
        assert!(!n.done(1));
        assert_eq!(n.due(), None, "a different announcement id changes nothing");
        n.done(2);
        n.observe(&id("1770"));
        assert_eq!(n.due(), None);
    }

    #[test]
    fn load_restores_seen_so_a_restart_is_quiet_for_the_same_firmware() {
        let mut n = Notices::default();
        n.load(&["1770".to_owned(), String::new()]);
        n.observe(&id("1770"));
        assert_eq!(n.due(), None);
        n.observe(&id("1771"));
        assert!(n.due().is_some(), "a different firmware is announced");
    }

    #[test]
    fn text_names_the_firmware() {
        assert!(text(&id("1770")).contains("1770"));
    }
}
