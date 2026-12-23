//! Packet encode and reply validation.
//!
//! Layout (little-endian): command (4), payload size (2), sequence (2),
//! error (4), padding (4), then the payload.

use crate::command::Command;
use crate::registers::RegisterId;
use core::fmt;

/// Length of the header on every message.
pub const HEADER_LEN: usize = 16;
/// Reply payload size for session start step 2.
pub const SESSION_START_2_REPLY_LEN: u16 = 84;
/// Largest read this project will ask for. Project choice, not a device fact:
/// the known registers are 27 bytes or less. Raise only with a review.
pub const MAX_READ_LENGTH: u16 = 256;

/// Why a request could not be built or a reply was rejected. Any of these
/// means the connection must be dropped.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ProtocolError {
    /// Read length was zero or above [`MAX_READ_LENGTH`].
    InvalidReadLength,
    /// Reply shorter than the 16-byte header.
    ShortReply {
        /// Bytes received.
        len: usize,
    },
    /// Reply carries a different command from the request.
    CommandMismatch {
        /// Command number in the reply.
        got: u32,
    },
    /// Reply error field is not zero.
    DeviceError {
        /// The error value.
        code: u32,
    },
    /// Reply sequence does not match the request.
    SequenceMismatch {
        /// Sequence sent.
        sent: u16,
        /// Sequence received.
        got: u16,
    },
    /// Declared payload size is not the size asked for.
    SizeMismatch {
        /// Size asked for.
        expected: u16,
        /// Size declared in the reply.
        got: u16,
    },
    /// Bytes received do not equal header plus declared payload.
    LengthMismatch {
        /// Header plus declared payload.
        declared: usize,
        /// Bytes received.
        actual: usize,
    },
}

impl fmt::Display for ProtocolError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ProtocolError::InvalidReadLength => f.write_str("invalid read length"),
            ProtocolError::ShortReply { len } => write!(f, "reply too short ({len} bytes)"),
            ProtocolError::CommandMismatch { got } => write!(f, "unexpected command {got:#x}"),
            ProtocolError::DeviceError { code } => write!(f, "device error {code:#x}"),
            ProtocolError::SequenceMismatch { sent, got } => {
                write!(f, "sequence mismatch (sent {sent}, got {got})")
            }
            ProtocolError::SizeMismatch { expected, got } => {
                write!(f, "payload size mismatch (expected {expected}, got {got})")
            }
            ProtocolError::LengthMismatch { declared, actual } => {
                write!(f, "length mismatch (declared {declared}, got {actual})")
            }
        }
    }
}

impl std::error::Error for ProtocolError {}

/// A request that can be sent. Built only through the three constructors,
/// so no other command or payload shape can exist.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Request {
    command: Command,
    sequence: u16,
    payload: Vec<u8>,
    reply_payload_len: u16,
}

impl Request {
    /// Session start, step 1. No payload, no reply payload.
    #[must_use]
    pub fn session_start_1(sequence: u16) -> Self {
        Self::new(Command::SessionStart1, sequence, Vec::new(), 0)
    }

    /// Session start, step 2. No payload, 84-byte reply payload.
    #[must_use]
    pub fn session_start_2(sequence: u16) -> Self {
        Self::new(
            Command::SessionStart2,
            sequence,
            Vec::new(),
            SESSION_START_2_REPLY_LEN,
        )
    }

    /// Read one known register. The only public way to ask for a read.
    #[must_use]
    pub fn read_register(sequence: u16, register: RegisterId) -> Self {
        let mut payload = Vec::with_capacity(8);
        payload.extend_from_slice(&register.offset().to_le_bytes());
        payload.extend_from_slice(&u32::from(register.length()).to_le_bytes());
        Self::new(Command::ReadData, sequence, payload, register.length())
    }

    /// Read data: offset (4 bytes) and length (4 bytes) as payload. Not
    /// public: only [`Request::read_register`] may build a read.
    ///
    /// # Errors
    /// [`ProtocolError::InvalidReadLength`] if `length` is 0 or above
    /// [`MAX_READ_LENGTH`].
    // Used by tests only; `read_register` is the public path.
    #[cfg_attr(not(test), allow(dead_code))]
    pub(crate) fn read_data(
        sequence: u16,
        offset: u32,
        length: u16,
    ) -> Result<Self, ProtocolError> {
        if length == 0 || length > MAX_READ_LENGTH {
            return Err(ProtocolError::InvalidReadLength);
        }
        let mut payload = Vec::with_capacity(8);
        payload.extend_from_slice(&offset.to_le_bytes());
        payload.extend_from_slice(&u32::from(length).to_le_bytes());
        Ok(Self::new(Command::ReadData, sequence, payload, length))
    }

    fn new(command: Command, sequence: u16, payload: Vec<u8>, reply_payload_len: u16) -> Self {
        Self {
            command,
            sequence,
            payload,
            reply_payload_len,
        }
    }

    /// The command.
    #[must_use]
    pub fn command(&self) -> Command {
        self.command
    }

    /// The sequence number.
    #[must_use]
    pub fn sequence(&self) -> u16 {
        self.sequence
    }

    /// The reply payload size this request expects.
    #[must_use]
    pub fn reply_payload_len(&self) -> u16 {
        self.reply_payload_len
    }

    /// Header plus payload, ready for the send control transfer.
    #[must_use]
    pub fn encode(&self) -> Vec<u8> {
        let mut out = Vec::with_capacity(HEADER_LEN + self.payload.len());
        out.extend_from_slice(&self.command.wire_value().to_le_bytes());
        // Payload is at most 8 bytes by construction.
        let size = u16::try_from(self.payload.len()).unwrap_or(u16::MAX);
        out.extend_from_slice(&size.to_le_bytes());
        out.extend_from_slice(&self.sequence.to_le_bytes());
        out.extend_from_slice(&[0u8; 8]); // error and padding, both zero
        out.extend_from_slice(&self.payload);
        out
    }
}

/// Check a reply against its request and return the payload.
///
/// Checks, in order: header present, command matches, error is zero,
/// sequence matches (a sent 1 may come back as 0), declared size equals the
/// size asked for, and the bytes received equal header plus declared size
/// (so a reply longer than the declared buffer is refused).
///
/// # Errors
/// The matching [`ProtocolError`] for the first failed check.
pub fn validate_reply<'a>(request: &Request, reply: &'a [u8]) -> Result<&'a [u8], ProtocolError> {
    let Some(header) = reply.get(..HEADER_LEN) else {
        return Err(ProtocolError::ShortReply { len: reply.len() });
    };
    let command = u32::from_le_bytes([header[0], header[1], header[2], header[3]]);
    let size = u16::from_le_bytes([header[4], header[5]]);
    let sequence = u16::from_le_bytes([header[6], header[7]]);
    let error = u32::from_le_bytes([header[8], header[9], header[10], header[11]]);

    if command != request.command.wire_value() {
        return Err(ProtocolError::CommandMismatch { got: command });
    }
    if error != 0 {
        return Err(ProtocolError::DeviceError { code: error });
    }
    let sequence_ok = sequence == request.sequence || (request.sequence == 1 && sequence == 0);
    if !sequence_ok {
        return Err(ProtocolError::SequenceMismatch {
            sent: request.sequence,
            got: sequence,
        });
    }
    if size != request.reply_payload_len {
        return Err(ProtocolError::SizeMismatch {
            expected: request.reply_payload_len,
            got: size,
        });
    }
    let declared = HEADER_LEN + usize::from(size);
    if reply.len() != declared {
        return Err(ProtocolError::LengthMismatch {
            declared,
            actual: reply.len(),
        });
    }
    Ok(&reply[HEADER_LEN..])
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Hand-built simulated reply, not device data.
    fn reply(command: u32, size: u16, seq: u16, error: u32, payload: &[u8]) -> Vec<u8> {
        let mut v = Vec::new();
        v.extend_from_slice(&command.to_le_bytes());
        v.extend_from_slice(&size.to_le_bytes());
        v.extend_from_slice(&seq.to_le_bytes());
        v.extend_from_slice(&error.to_le_bytes());
        v.extend_from_slice(&[0; 4]);
        v.extend_from_slice(payload);
        v
    }

    #[test]
    fn encodes_session_start_1_golden_bytes() {
        let bytes = Request::session_start_1(1).encode();
        let expected = [0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0];
        assert_eq!(bytes, expected);
    }

    #[test]
    fn encodes_session_start_2_golden_bytes() {
        let bytes = Request::session_start_2(1).encode();
        let expected = [2, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0];
        assert_eq!(bytes, expected);
    }

    #[test]
    fn encodes_read_data_golden_bytes() {
        let bytes = Request::read_data(5, 0x1BE, 8).unwrap().encode();
        let expected = [
            0x00, 0x00, 0x80, 0x00, // command 0x00800000
            8, 0, // payload size
            5, 0, // sequence
            0, 0, 0, 0, 0, 0, 0, 0, // error, padding
            0xBE, 0x01, 0, 0, // offset
            8, 0, 0, 0, // length
        ];
        assert_eq!(bytes, expected);
    }

    #[test]
    fn read_register_encodes_the_table_offset_and_length() {
        let bytes = Request::read_register(5, RegisterId::Inputs).encode();
        assert_eq!(bytes, Request::read_data(5, 0x1BE, 8).unwrap().encode());
        let panel = Request::read_register(1, RegisterId::Panel);
        assert_eq!(panel.reply_payload_len(), 27);
    }

    #[test]
    fn reply_padding_is_not_checked() {
        // The facts page lists four required reply checks (command, sequence,
        // size, error) and says padding is zero in a request. Padding is not
        // one of the required checks, so a non-zero value is accepted. This
        // test records that intent. Decision (conformance review of pull
        // request 5, decision 1): padding stays unchecked and no new check
        // is added, so a harmless firmware difference is never a refusal.
        let req = Request::session_start_1(1);
        let mut r = reply(0, 0, 1, 0, &[]);
        r[12] = 1;
        assert!(validate_reply(&req, &r).is_ok());
    }

    #[test]
    fn read_length_bounds() {
        assert_eq!(
            Request::read_data(1, 0, 0),
            Err(ProtocolError::InvalidReadLength)
        );
        assert!(Request::read_data(1, 0, MAX_READ_LENGTH).is_ok());
        assert_eq!(
            Request::read_data(1, 0, MAX_READ_LENGTH + 1),
            Err(ProtocolError::InvalidReadLength)
        );
    }

    #[test]
    fn good_reply_returns_payload() {
        let req = Request::read_data(3, 0x9C, 3).unwrap();
        let r = reply(0x0080_0000, 3, 3, 0, &[7, 8, 9]);
        assert_eq!(validate_reply(&req, &r), Ok(&[7u8, 8, 9][..]));
    }

    #[test]
    fn session_start_2_expects_84_bytes() {
        let req = Request::session_start_2(1);
        let r = reply(2, 84, 1, 0, &[0; 84]);
        assert_eq!(validate_reply(&req, &r).map(<[u8]>::len), Ok(84));
        let short = reply(2, 83, 1, 0, &[0; 83]);
        assert_eq!(
            validate_reply(&req, &short),
            Err(ProtocolError::SizeMismatch {
                expected: 84,
                got: 83
            })
        );
    }

    #[test]
    fn sent_sequence_one_may_return_zero_only() {
        let one = Request::session_start_1(1);
        assert!(validate_reply(&one, &reply(0, 0, 0, 0, &[])).is_ok());
        let two = Request::session_start_1(2);
        assert_eq!(
            validate_reply(&two, &reply(0, 0, 0, 0, &[])),
            Err(ProtocolError::SequenceMismatch { sent: 2, got: 0 })
        );
        assert_eq!(
            validate_reply(&one, &reply(0, 0, 2, 0, &[])),
            Err(ProtocolError::SequenceMismatch { sent: 1, got: 2 })
        );
    }

    #[test]
    fn wrong_command_is_refused() {
        let req = Request::session_start_1(1);
        assert_eq!(
            validate_reply(&req, &reply(2, 0, 1, 0, &[])),
            Err(ProtocolError::CommandMismatch { got: 2 })
        );
    }

    #[test]
    fn nonzero_error_is_refused() {
        let req = Request::session_start_1(1);
        assert_eq!(
            validate_reply(&req, &reply(0, 0, 1, 9, &[])),
            Err(ProtocolError::DeviceError { code: 9 })
        );
    }

    #[test]
    fn short_and_empty_replies_are_refused() {
        let req = Request::session_start_1(1);
        assert_eq!(
            validate_reply(&req, &[]),
            Err(ProtocolError::ShortReply { len: 0 })
        );
        assert_eq!(
            validate_reply(&req, &[0; 15]),
            Err(ProtocolError::ShortReply { len: 15 })
        );
    }

    #[test]
    fn truncated_and_overlong_replies_are_refused() {
        let req = Request::read_data(1, 0, 4).unwrap();
        let truncated = reply(0x0080_0000, 4, 1, 0, &[1, 2]);
        assert_eq!(
            validate_reply(&req, &truncated),
            Err(ProtocolError::LengthMismatch {
                declared: 20,
                actual: 18
            })
        );
        let overlong = reply(0x0080_0000, 4, 1, 0, &[1, 2, 3, 4, 5]);
        assert_eq!(
            validate_reply(&req, &overlong),
            Err(ProtocolError::LengthMismatch {
                declared: 20,
                actual: 21
            })
        );
    }

    #[test]
    fn read_reply_size_must_equal_size_asked() {
        let req = Request::read_data(1, 0, 4).unwrap();
        assert_eq!(
            validate_reply(&req, &reply(0x0080_0000, 5, 1, 0, &[0; 5])),
            Err(ProtocolError::SizeMismatch {
                expected: 4,
                got: 5
            })
        );
    }
}
