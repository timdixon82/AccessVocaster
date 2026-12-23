//! The simulated transport: a recording stand-in for a Vocaster, driven by a
//! scenario timeline on a virtual clock. No USB, no real identifiers.
//!
//! Scenario text, one action per line: `<milliseconds> <action>`. Actions:
//! `plug`, `unplug`, `busy=<1|0>`, `stall=<1|0>`, `garbage=<1|0>`,
//! `error_field=<1|0>`, `overlong=<1|0>`, `firmware=<number>`,
//! `mute=<h>,<g>`, `gain=<h>,<g>`, `enhance=<h>,<g>`, `selection=<host|guest>`,
//! `notify=<number>`, `end`. Lines starting with `#` are comments.

use crate::{DeviceInfo, InterfaceInfo, Transport, TransportError};
use std::cell::RefCell;
use std::collections::VecDeque;
use std::rc::Rc;
use std::time::Duration;
use vocaster_protocol::{HEADER_LEN, PRODUCT_ID, RegisterId, VENDOR_ID};

/// One call that reached the transport, in order.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Call {
    /// `open`.
    Open,
    /// `close`.
    Close,
    /// A control transfer to the device.
    ControlOut {
        /// Request type byte.
        request_type: u8,
        /// Request number.
        request: u8,
        /// Command number from the header, when the data holds one.
        command: Option<u32>,
    },
    /// A control transfer from the device.
    ControlIn {
        /// Request type byte.
        request_type: u8,
        /// Request number.
        request: u8,
        /// Declared buffer length.
        max_len: usize,
        /// Timeout used.
        timeout_ms: u64,
    },
    /// A notification wait.
    Wait {
        /// Timeout in milliseconds.
        timeout_ms: u64,
    },
}

/// A change to the simulated device or bus.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Action {
    /// The device appears.
    Plug,
    /// The device disappears.
    Unplug,
    /// Another program holds the control interface.
    Busy(bool),
    /// Transfers stall until they time out.
    Stall(bool),
    /// Replies are garbage.
    Garbage(bool),
    /// Replies carry a nonzero error field.
    ErrorField(bool),
    /// Replies are one byte longer than declared.
    Overlong(bool),
    /// Firmware number changes.
    Firmware(u16),
    /// Mute bytes for Host and Guest.
    Mute(u8, u8),
    /// Gain for Host and Guest.
    Gain(u8, u8),
    /// Enhance bytes for Host and Guest.
    Enhance(u8, u8),
    /// Panel selection byte.
    Selection(u8),
    /// An unsolicited notification word.
    Notify(u32),
}

/// The simulated world. Shared between the transport and test code.
#[derive(Debug)]
pub struct World {
    time_ms: u64,
    schedule: VecDeque<(u64, Action)>,
    end_ms: Option<u64>,
    plugged: bool,
    busy: bool,
    stall: bool,
    garbage: bool,
    error_field: bool,
    overlong: bool,
    bcd_device: u16,
    interface: InterfaceInfo,
    vendor: u16,
    product: u16,
    inputs: [u8; 8],
    panel: [u8; 27],
    bluetooth: [u8; 2],
    open: bool,
    max_open: u32,
    opens: u32,
    closes: u32,
    pending_reply: Option<Vec<u8>>,
    notifications: VecDeque<u32>,
    calls: Vec<Call>,
    /// Virtual cost of one control transfer.
    transfer_ms: u64,
}

impl World {
    fn new() -> Self {
        let mut panel = [0u8; 27];
        panel[3] = 40;
        panel[4] = 40;
        Self {
            time_ms: 0,
            schedule: VecDeque::new(),
            end_ms: None,
            plugged: false,
            busy: false,
            stall: false,
            garbage: false,
            error_field: false,
            overlong: false,
            bcd_device: 1769,
            interface: InterfaceInfo {
                number: 3,
                class: 255,
                has_interrupt_in: true,
            },
            vendor: VENDOR_ID,
            product: PRODUCT_ID,
            inputs: [0; 8],
            panel,
            bluetooth: [1, 12],
            open: false,
            max_open: 0,
            opens: 0,
            closes: 0,
            pending_reply: None,
            notifications: VecDeque::new(),
            calls: Vec::new(),
            transfer_ms: 1,
        }
    }

    fn apply_due(&mut self) {
        while self
            .schedule
            .front()
            .is_some_and(|(at, _)| *at <= self.time_ms)
        {
            if let Some((_, a)) = self.schedule.pop_front() {
                self.apply(a);
            }
        }
    }

    fn advance(&mut self, ms: u64) {
        self.time_ms += ms;
        self.apply_due();
    }

    fn apply(&mut self, a: Action) {
        match a {
            Action::Plug => self.plugged = true,
            Action::Unplug => {
                self.plugged = false;
                self.pending_reply = None;
                self.notifications.clear();
            }
            Action::Busy(b) => self.busy = b,
            Action::Stall(b) => self.stall = b,
            Action::Garbage(b) => self.garbage = b,
            Action::ErrorField(b) => self.error_field = b,
            Action::Overlong(b) => self.overlong = b,
            Action::Firmware(n) => self.bcd_device = n,
            Action::Mute(h, g) => {
                self.inputs[0] = h;
                self.inputs[1] = g;
            }
            Action::Gain(h, g) => {
                self.panel[3] = h;
                self.panel[4] = g;
            }
            Action::Enhance(h, g) => {
                self.inputs[6] = h;
                self.inputs[7] = g;
            }
            Action::Selection(s) => self.panel[18] = s,
            Action::Notify(n) => self.notifications.push_back(n),
        }
    }

    fn register(&self, offset: u32, length: u32) -> Option<&[u8]> {
        let id = RegisterId::from_offset_length(offset, u16::try_from(length).ok()?)?;
        Some(match id {
            RegisterId::Inputs => &self.inputs[..],
            RegisterId::Panel => &self.panel[..],
            RegisterId::Bluetooth => &self.bluetooth[..],
        })
    }

    fn make_reply(&self, data: &[u8]) -> Vec<u8> {
        if self.garbage {
            return vec![0xAA; 7];
        }
        let word = |at: usize, n: usize| -> u64 {
            data.get(at..at + n).map_or(0, |b| {
                b.iter().rev().fold(0, |a, x| (a << 8) | u64::from(*x))
            })
        };
        let command = word(0, 4) as u32;
        let sequence = word(6, 2) as u16;
        let payload: Vec<u8> = match command {
            2 => vec![0; 84],
            0x0080_0000 => self
                .register(word(HEADER_LEN, 4) as u32, word(HEADER_LEN + 4, 4) as u32)
                .map(<[u8]>::to_vec)
                .unwrap_or_default(),
            _ => Vec::new(),
        };
        let mut out = Vec::new();
        out.extend_from_slice(&command.to_le_bytes());
        out.extend_from_slice(&(payload.len() as u16).to_le_bytes());
        out.extend_from_slice(&sequence.to_le_bytes());
        out.extend_from_slice(&u32::from(self.error_field).to_le_bytes());
        out.extend_from_slice(&[0; 4]);
        out.extend_from_slice(&payload);
        if self.overlong {
            out.push(0);
        }
        out
    }
}

/// A shared view of the simulated world, for tests and the reader's clock.
#[derive(Clone, Debug)]
pub struct SimHandle(Rc<RefCell<World>>);

impl SimHandle {
    /// Virtual time in milliseconds.
    #[must_use]
    pub fn now_ms(&self) -> u64 {
        self.0.borrow().time_ms
    }

    /// Move virtual time forward and apply due scenario actions.
    pub fn advance(&self, ms: u64) {
        self.0.borrow_mut().advance(ms);
    }

    /// When the scenario says to stop, if it does.
    #[must_use]
    pub fn end_ms(&self) -> Option<u64> {
        self.0.borrow().end_ms
    }

    /// Apply an action now.
    pub fn apply(&self, action: Action) {
        self.0.borrow_mut().apply(action);
    }

    /// Every call that reached the transport.
    #[must_use]
    pub fn calls(&self) -> Vec<Call> {
        self.0.borrow().calls.clone()
    }

    /// Calls to `open` that reached the device.
    #[must_use]
    pub fn opens(&self) -> u32 {
        self.0.borrow().opens
    }

    /// Calls to `close`.
    #[must_use]
    pub fn closes(&self) -> u32 {
        self.0.borrow().closes
    }

    /// Most handles open at once. More than one means a leak.
    #[must_use]
    pub fn max_open(&self) -> u32 {
        self.0.borrow().max_open
    }

    /// True while a handle is open.
    #[must_use]
    pub fn is_open(&self) -> bool {
        self.0.borrow().open
    }

    /// Change what the device reports about itself.
    pub fn set_identity(&self, vendor: u16, product: u16) {
        let mut w = self.0.borrow_mut();
        w.vendor = vendor;
        w.product = product;
    }

    /// Change the interface the device reports.
    pub fn set_interface(&self, interface: InterfaceInfo) {
        self.0.borrow_mut().interface = interface;
    }

    /// Make the simulated device present from now on.
    pub fn plug(&self) {
        self.apply(Action::Plug);
    }
}

/// The simulated transport.
#[derive(Debug)]
pub struct SimTransport(Rc<RefCell<World>>);

impl Default for SimTransport {
    fn default() -> Self {
        Self::new()
    }
}

impl SimTransport {
    /// An unplugged device with no scenario.
    #[must_use]
    pub fn new() -> Self {
        Self(Rc::new(RefCell::new(World::new())))
    }

    /// A transport driven by scenario text.
    ///
    /// # Errors
    /// A message naming the bad line.
    pub fn from_scenario(text: &str) -> Result<Self, String> {
        let t = Self::new();
        let mut schedule = Vec::new();
        let mut end = None;
        for (n, line) in text.lines().enumerate() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let bad = || format!("scenario line {}: cannot read {line:?}", n + 1);
            let mut parts = line.split_whitespace();
            let at: u64 = parts.next().and_then(|p| p.parse().ok()).ok_or_else(bad)?;
            let word = parts.next().ok_or_else(bad)?;
            if word == "end" {
                end = Some(at);
                continue;
            }
            schedule.push((at, parse_action(word).ok_or_else(bad)?));
        }
        schedule.sort_by_key(|(at, _)| *at);
        let mut w = t.0.borrow_mut();
        w.schedule = schedule.into();
        w.end_ms = end;
        drop(w);
        Ok(t)
    }

    /// A shared view of the world.
    #[must_use]
    pub fn handle(&self) -> SimHandle {
        SimHandle(self.0.clone())
    }
}

fn parse_action(word: &str) -> Option<Action> {
    if word == "plug" {
        return Some(Action::Plug);
    }
    if word == "unplug" {
        return Some(Action::Unplug);
    }
    let (key, value) = word.split_once('=')?;
    let flag = || match value {
        "1" => Some(true),
        "0" => Some(false),
        _ => None,
    };
    let pair = || {
        let (a, b) = value.split_once(',')?;
        Some((a.parse::<u8>().ok()?, b.parse::<u8>().ok()?))
    };
    Some(match key {
        "busy" => Action::Busy(flag()?),
        "stall" => Action::Stall(flag()?),
        "garbage" => Action::Garbage(flag()?),
        "error_field" => Action::ErrorField(flag()?),
        "overlong" => Action::Overlong(flag()?),
        "firmware" => Action::Firmware(value.parse().ok()?),
        "mute" => {
            let (h, g) = pair()?;
            Action::Mute(h, g)
        }
        "gain" => {
            let (h, g) = pair()?;
            Action::Gain(h, g)
        }
        "enhance" => {
            let (h, g) = pair()?;
            Action::Enhance(h, g)
        }
        "selection" => Action::Selection(match value {
            "host" => 0,
            "guest" => 1,
            _ => return None,
        }),
        "notify" => Action::Notify(value.parse().ok()?),
        _ => return None,
    })
}

impl Transport for SimTransport {
    fn open(&mut self) -> Result<DeviceInfo, TransportError> {
        let mut w = self.0.borrow_mut();
        w.apply_due();
        if !w.plugged {
            return Err(TransportError::NotFound);
        }
        w.advance(1);
        if w.busy {
            return Err(TransportError::Busy);
        }
        w.calls.push(Call::Open);
        w.opens += 1;
        // A second open while one is held is a leaked handle. Count it.
        let held = u32::from(w.open) + 1;
        w.max_open = w.max_open.max(held);
        w.open = true;
        Ok(DeviceInfo {
            vendor: w.vendor,
            product: w.product,
            bcd_device: w.bcd_device,
            interface: w.interface,
        })
    }

    fn control_out(
        &mut self,
        request_type: u8,
        request: u8,
        data: &[u8],
        timeout: Duration,
    ) -> Result<(), TransportError> {
        let mut w = self.0.borrow_mut();
        let command = data
            .get(..4)
            .map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]));
        w.calls.push(Call::ControlOut {
            request_type,
            request,
            command,
        });
        w.apply_due();
        if !w.open || !w.plugged {
            return Err(TransportError::Io);
        }
        if w.stall {
            w.advance(timeout.as_millis() as u64);
            return Err(TransportError::Timeout);
        }
        let reply = w.make_reply(data);
        w.pending_reply = Some(reply);
        w.notifications.push_back(1);
        let cost = w.transfer_ms;
        w.advance(cost);
        Ok(())
    }

    fn control_in(
        &mut self,
        request_type: u8,
        request: u8,
        max_len: usize,
        timeout: Duration,
    ) -> Result<Vec<u8>, TransportError> {
        let mut w = self.0.borrow_mut();
        w.calls.push(Call::ControlIn {
            request_type,
            request,
            max_len,
            timeout_ms: timeout.as_millis() as u64,
        });
        w.apply_due();
        if !w.open || !w.plugged {
            return Err(TransportError::Io);
        }
        if w.stall {
            w.advance(timeout.as_millis() as u64);
            return Err(TransportError::Timeout);
        }
        let cost = w.transfer_ms;
        w.advance(cost);
        if request == 0 {
            return Ok(vec![0; max_len.min(24)]);
        }
        w.pending_reply.take().ok_or(TransportError::Io)
    }

    fn wait_notification(&mut self, timeout: Duration) -> Result<Option<u32>, TransportError> {
        let mut w = self.0.borrow_mut();
        w.calls.push(Call::Wait {
            timeout_ms: timeout.as_millis() as u64,
        });
        w.apply_due();
        if !w.open || !w.plugged {
            return Err(TransportError::Io);
        }
        if let Some(n) = w.notifications.pop_front() {
            return Ok(Some(n));
        }
        w.advance(timeout.as_millis() as u64);
        if !w.plugged {
            return Err(TransportError::Io);
        }
        Ok(w.notifications.pop_front())
    }

    fn pause(&mut self, duration: Duration) {
        self.0.borrow_mut().advance(duration.as_millis() as u64);
    }

    fn close(&mut self) {
        let mut w = self.0.borrow_mut();
        if w.open {
            w.calls.push(Call::Close);
            w.closes += 1;
            w.open = false;
        }
    }
}
