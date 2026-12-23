//! The rule-enforcing session over a [`Transport`].

use crate::error::{Refusal, TransportError};
use crate::{DeviceInfo, Transport};
use std::time::Duration;
use vocaster_protocol::{
    Command, FirmwareId, HEADER_LEN, RegisterId, Request, check_device,
    is_allowed_control_transfer, validate_reply,
};

/// The control interface number. Interfaces 0 to 2 are audio and are never
/// touched.
pub const CONTROL_INTERFACE: u8 = 3;

/// The longest any transfer or wait may take (rule 4).
pub const MAX_TRANSFER_TIMEOUT: Duration = Duration::from_secs(1);

/// Timeout for each of the two control transfers in one exchange.
pub const EXCHANGE_TRANSFER_TIMEOUT: Duration = Duration::from_millis(250);
/// One notification wait while a reply is pending.
pub const NOTIFICATION_POLL: Duration = Duration::from_millis(100);
/// Notification waits before giving up on a reply. With the two transfer
/// timeouts, one exchange takes at most 1 s, so a stalled device cannot hold
/// the reader silent past the supervisor's 3 s watchdog.
pub const NOTIFICATION_POLLS: u32 = 5;

/// Vendor-specific interface class.
const VENDOR_CLASS: u8 = 255;
/// Start-up read length (facts page).
const STARTUP_READ_LEN: usize = 24;
/// Pause after the start-up read (facts page).
const STARTUP_PAUSE: Duration = Duration::from_millis(20);

/// The transfer gate (rules 3 and 4). Every control transfer passes it
/// before reaching a transport, and the real transport calls it again.
///
/// # Errors
/// [`Refusal::ForbiddenTransfer`] or [`Refusal::BadTimeout`].
pub fn check_transfer(
    request_type: u8,
    request: u8,
    timeout: Duration,
) -> Result<(), TransportError> {
    if !is_allowed_control_transfer(request_type, request) {
        return Err(TransportError::Refused(Refusal::ForbiddenTransfer));
    }
    if timeout.is_zero() || timeout > MAX_TRANSFER_TIMEOUT {
        return Err(TransportError::Refused(Refusal::BadTimeout));
    }
    Ok(())
}

#[derive(Debug)]
struct Session {
    sequence: u16,
    session_start_sent: [bool; 2],
}

/// A transport plus the rules. This is what the reader uses.
pub struct Device<T: Transport> {
    transport: T,
    session: Option<Session>,
}

impl<T: Transport> Device<T> {
    /// Wrap a transport. Nothing is opened yet.
    pub fn new(transport: T) -> Self {
        Self {
            transport,
            session: None,
        }
    }

    /// The transport underneath, for tests and the virtual clock.
    pub fn transport(&self) -> &T {
        &self.transport
    }

    /// True while a session is open.
    pub fn is_open(&self) -> bool {
        self.session.is_some()
    }

    /// Open the device, run the session start and return the firmware
    /// identity. Any failure closes the transport again.
    ///
    /// # Errors
    /// [`TransportError`]: not found, busy, refused, timeout, I/O or an
    /// invalid reply.
    pub fn open(&mut self) -> Result<FirmwareId, TransportError> {
        self.close();
        let info = self.transport.open()?;
        match self.start(info) {
            Ok(id) => Ok(id),
            Err(e) => {
                self.close();
                Err(e)
            }
        }
    }

    fn start(&mut self, info: DeviceInfo) -> Result<FirmwareId, TransportError> {
        // Rule 1: the device must be on the table, whatever the transport did.
        let status = check_device(info.vendor, info.product, info.bcd_device)
            .map_err(|_| TransportError::Refused(Refusal::NotSupportedDevice))?;
        // Rule 2: interface 3, vendor class, interrupt-in endpoint.
        let i = info.interface;
        if i.number != CONTROL_INTERFACE || i.class != VENDOR_CLASS || !i.has_interrupt_in {
            return Err(TransportError::Refused(Refusal::WrongInterface));
        }
        self.session = Some(Session {
            sequence: 1,
            session_start_sent: [false; 2],
        });
        // Start-up read, pause, then the two session-start commands, once each.
        check_transfer(0xA1, 0, EXCHANGE_TRANSFER_TIMEOUT)?;
        let startup =
            self.transport
                .control_in(0xA1, 0, STARTUP_READ_LEN, EXCHANGE_TRANSFER_TIMEOUT)?;
        if startup.len() > STARTUP_READ_LEN {
            return Err(TransportError::Io);
        }
        self.transport.pause(STARTUP_PAUSE);
        self.exchange(&Request::session_start_1(1))?;
        self.exchange(&Request::session_start_2(1))?;
        Ok(FirmwareId::from_status(status))
    }

    /// Read one register and return its validated payload.
    ///
    /// # Errors
    /// [`TransportError`]; [`TransportError::InvalidReply`] means the reply
    /// failed a structural check and the payload must not be used.
    pub fn read_register(&mut self, register: RegisterId) -> Result<Vec<u8>, TransportError> {
        let sequence = self.next_sequence()?;
        self.exchange(&Request::read_register(sequence, register))
    }

    /// Wait for a notification. Returns its first four bytes, or `None`.
    ///
    /// # Errors
    /// [`TransportError::NotOpen`], a [`Refusal::BadTimeout`] refusal, or an
    /// I/O error.
    pub fn wait_notification(&mut self, timeout: Duration) -> Result<Option<u32>, TransportError> {
        self.session.as_ref().ok_or(TransportError::NotOpen)?;
        if timeout.is_zero() || timeout > MAX_TRANSFER_TIMEOUT {
            return Err(TransportError::Refused(Refusal::BadTimeout));
        }
        self.transport.wait_notification(timeout)
    }

    /// Release the claim. Safe to call at any time.
    pub fn close(&mut self) {
        self.session = None;
        self.transport.close();
    }

    fn next_sequence(&mut self) -> Result<u16, TransportError> {
        let s = self.session.as_mut().ok_or(TransportError::NotOpen)?;
        // Session start used 1; reads count up from 2 and wrap past 0 and 1.
        s.sequence = s.sequence.wrapping_add(1).max(2);
        Ok(s.sequence)
    }

    /// Send one request and return its validated reply payload.
    fn exchange(&mut self, request: &Request) -> Result<Vec<u8>, TransportError> {
        let session = self.session.as_mut().ok_or(TransportError::NotOpen)?;
        // Rule 5: a session-start command is sent at most once per open.
        let slot = match request.command() {
            Command::SessionStart1 => Some(0),
            Command::SessionStart2 => Some(1),
            Command::ReadData => None,
        };
        if let Some(i) = slot {
            if session.session_start_sent[i] {
                return Err(TransportError::Refused(Refusal::SessionStartRepeated));
            }
            session.session_start_sent[i] = true;
        }
        let t = EXCHANGE_TRANSFER_TIMEOUT;
        check_transfer(0x21, 2, t)?;
        self.transport.control_out(0x21, 2, &request.encode(), t)?;
        self.wait_reply_ready()?;
        check_transfer(0xA1, 3, t)?;
        let expected = HEADER_LEN + usize::from(request.reply_payload_len());
        let reply = self.transport.control_in(0xA1, 3, expected, t)?;
        // Rule 5: a reply longer than the declared buffer is refused.
        if reply.len() > expected {
            return Err(TransportError::InvalidReply(
                vocaster_protocol::ProtocolError::LengthMismatch {
                    declared: expected,
                    actual: reply.len(),
                },
            ));
        }
        validate_reply(request, &reply)
            .map(<[u8]>::to_vec)
            .map_err(TransportError::InvalidReply)
    }

    /// Wait up to five polls of 100 ms for bit 0 (reply ready).
    fn wait_reply_ready(&mut self) -> Result<(), TransportError> {
        for _ in 0..NOTIFICATION_POLLS {
            if let Some(n) = self.transport.wait_notification(NOTIFICATION_POLL)?
                && n & 1 == 1
            {
                return Ok(());
            }
        }
        Err(TransportError::Timeout)
    }
}
