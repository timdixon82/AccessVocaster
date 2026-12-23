//! The closed command allow-list and the control-transfer gate.

/// The only three commands this project may send. A fourth needs a new
/// security review. There is deliberately no constructor from a number.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Command {
    /// Session start, step 1 (wire value 0). Initialises the session only.
    SessionStart1,
    /// Session start, step 2 (wire value 2). Initialises the session only.
    SessionStart2,
    /// Read data (wire value 0x0080_0000). Read-only.
    ReadData,
}

impl Command {
    /// Every allowed command.
    pub const ALL: [Command; 3] = [
        Command::SessionStart1,
        Command::SessionStart2,
        Command::ReadData,
    ];

    /// The number sent on the wire.
    #[must_use]
    pub const fn wire_value(self) -> u32 {
        match self {
            Command::SessionStart1 => 0,
            Command::SessionStart2 => 2,
            Command::ReadData => 0x0080_0000,
        }
    }
}

/// True only for the control transfers the facts page lists: send a command
/// (type 0x21, request 2), read a reply (type 0xA1, request 3) and the
/// start-up read (type 0xA1, request 0). Everything else is refused.
#[must_use]
pub const fn is_allowed_control_transfer(request_type: u8, request: u8) -> bool {
    matches!((request_type, request), (0x21, 2) | (0xA1, 3) | (0xA1, 0))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wire_values_match_the_facts_page() {
        assert_eq!(Command::SessionStart1.wire_value(), 0);
        assert_eq!(Command::SessionStart2.wire_value(), 2);
        assert_eq!(Command::ReadData.wire_value(), 0x0080_0000);
    }

    #[test]
    fn allow_list_has_exactly_three_distinct_values() {
        let mut v: Vec<u32> = Command::ALL.iter().map(|c| c.wire_value()).collect();
        v.sort_unstable();
        v.dedup();
        assert_eq!(v.len(), 3);
    }

    #[test]
    fn known_transfers_pass() {
        assert!(is_allowed_control_transfer(0x21, 2));
        assert!(is_allowed_control_transfer(0xA1, 3));
        assert!(is_allowed_control_transfer(0xA1, 0));
    }

    #[test]
    fn forbidden_direction_or_request_is_refused() {
        // Wrong direction for each known request.
        assert!(!is_allowed_control_transfer(0xA1, 2));
        assert!(!is_allowed_control_transfer(0x21, 3));
        assert!(!is_allowed_control_transfer(0x21, 0));
        // Unknown request numbers and standard requests such as set configuration.
        assert!(!is_allowed_control_transfer(0x21, 1));
        assert!(!is_allowed_control_transfer(0x00, 9));
        assert!(!is_allowed_control_transfer(0x00, 0));
    }

    #[test]
    fn every_transfer_outside_the_three_is_refused() {
        let mut allowed = 0;
        for t in 0..=255u8 {
            for r in 0..=255u8 {
                if is_allowed_control_transfer(t, r) {
                    allowed += 1;
                }
            }
        }
        assert_eq!(allowed, 3);
    }
}
