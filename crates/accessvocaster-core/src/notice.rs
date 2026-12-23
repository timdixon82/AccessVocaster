//! The untested-firmware notice: once per firmware identity.

use vocaster_protocol::FirmwareId;

/// Most identities remembered. A device has one firmware, so this is a
/// safety bound, not a limit anyone should reach.
const MAX_SEEN: usize = 32;

/// Which untested firmware identities have already been announced. Holds
/// bounded identity text only.
#[derive(Debug, Default)]
pub struct Notices {
    seen: Vec<FirmwareId>,
    current: Option<FirmwareId>,
}

impl Notices {
    /// Record the firmware now in use. Returns true when its notice is due:
    /// untested and not announced before.
    pub fn observe(&mut self, id: &FirmwareId, tested: bool) -> bool {
        self.current = (!tested).then(|| id.clone());
        if tested || self.seen.contains(id) {
            return false;
        }
        if self.seen.len() >= MAX_SEEN {
            self.seen.remove(0);
        }
        self.seen.push(id.clone());
        true
    }

    /// Forget the current firmware (device gone).
    pub fn clear_current(&mut self) {
        self.current = None;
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
    fn once_per_identity_and_again_for_a_different_one() {
        let mut n = Notices::default();
        assert!(n.observe(&id("1770"), false));
        assert!(!n.observe(&id("1770"), false));
        assert!(n.observe(&id("1771"), false));
        assert!(!n.observe(&id("1770"), false));
        assert!(!n.observe(&id("1769"), true));
        assert_eq!(n.status_line(), None);
    }

    #[test]
    fn text_names_the_firmware() {
        assert!(text(&id("1770")).contains("1770"));
    }
}
