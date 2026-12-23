//! Parser for one line from the reader process. The line is untrusted input.
//!
//! The schema is `docs/reader-protocol.md`, version 1. Rules: a line is at
//! most [`MAX_LINE_LEN`] bytes; every object has exactly the keys its kind
//! allows (no unknown key, no missing key, no duplicate); numbers are plain
//! unsigned integers; there are no escapes in strings. Field values pass the
//! protocol crate's capability table checks, and a firmware identity never
//! widens what may be reported. The parser never panics on any input.

use crate::api::{FaultCode, ReaderMessage};
use vocaster_protocol::capability::{Check, FieldId, lookup, may_report};
use vocaster_protocol::{Field, FirmwareId, Mic, MicState, Snapshot};

/// Longest line accepted, in bytes, not counting the line end.
pub const MAX_LINE_LEN: usize = 4096;

/// The only protocol version understood.
pub const PROTOCOL_VERSION: u64 = 1;

/// Why a line was refused. Every variant means the line is dropped.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LineError {
    /// Longer than [`MAX_LINE_LEN`].
    TooLong,
    /// Not UTF-8, or holds a line break.
    NotText,
    /// Not valid in the restricted JSON shape.
    Syntax,
    /// The version is not 1.
    UnknownVersion,
    /// The kind is not snapshot, fault or heartbeat.
    UnknownKind,
    /// A key that the schema does not list, or a repeated key.
    UnknownField,
    /// A key the schema requires is missing.
    MissingField,
    /// A value of the wrong type or outside its allowed range.
    BadValue,
    /// The firmware text failed validation.
    BadFirmware,
}

#[derive(Debug)]
enum Value<'a> {
    Int(u64),
    Bool(bool),
    Str(&'a str),
    Object(Vec<(&'a str, Value<'a>)>),
}

struct Cursor<'a> {
    text: &'a str,
    pos: usize,
}

impl<'a> Cursor<'a> {
    fn peek(&self) -> Option<u8> {
        self.text.as_bytes().get(self.pos).copied()
    }

    fn eat(&mut self, byte: u8) -> Result<(), LineError> {
        if self.peek() == Some(byte) {
            self.pos += 1;
            Ok(())
        } else {
            Err(LineError::Syntax)
        }
    }

    fn string(&mut self) -> Result<&'a str, LineError> {
        self.eat(b'"')?;
        let start = self.pos;
        loop {
            match self.peek() {
                Some(b'"') => break,
                // No escapes and no control characters: nothing legitimate needs them.
                Some(b) if b == b'\\' || b < 0x20 => return Err(LineError::Syntax),
                Some(_) => self.pos += 1,
                None => return Err(LineError::Syntax),
            }
        }
        let s = self.text.get(start..self.pos).ok_or(LineError::Syntax)?;
        self.pos += 1;
        Ok(s)
    }

    fn integer(&mut self) -> Result<u64, LineError> {
        let start = self.pos;
        while self.peek().is_some_and(|b| b.is_ascii_digit()) {
            self.pos += 1;
        }
        let digits = self.text.get(start..self.pos).ok_or(LineError::Syntax)?;
        if digits.is_empty() || digits.len() > 18 || (digits.len() > 1 && digits.starts_with('0')) {
            return Err(LineError::Syntax);
        }
        digits.parse().map_err(|_| LineError::Syntax)
    }

    fn keyword(&mut self, word: &str) -> Result<(), LineError> {
        if self
            .text
            .get(self.pos..)
            .is_some_and(|r| r.starts_with(word))
        {
            self.pos += word.len();
            Ok(())
        } else {
            Err(LineError::Syntax)
        }
    }

    /// `depth` is 0 for the top object and 1 for `fields`; deeper is refused.
    fn value(&mut self, depth: u8) -> Result<Value<'a>, LineError> {
        match self.peek() {
            Some(b'{') if depth < 2 => self.object(depth).map(Value::Object),
            Some(b'"') => self.string().map(Value::Str),
            Some(b't') => self.keyword("true").map(|()| Value::Bool(true)),
            Some(b'f') => self.keyword("false").map(|()| Value::Bool(false)),
            Some(b) if b.is_ascii_digit() => self.integer().map(Value::Int),
            _ => Err(LineError::Syntax),
        }
    }

    fn object(&mut self, depth: u8) -> Result<Vec<(&'a str, Value<'a>)>, LineError> {
        self.eat(b'{')?;
        let mut out: Vec<(&'a str, Value<'a>)> = Vec::new();
        if self.peek() == Some(b'}') {
            self.pos += 1;
            return Ok(out);
        }
        loop {
            let key = self.string()?;
            if out.iter().any(|(k, _)| *k == key) {
                return Err(LineError::UnknownField);
            }
            self.eat(b':')?;
            let v = self.value(depth + 1)?;
            out.push((key, v));
            // Few keys by schema; a long object cannot be valid.
            if out.len() > 32 {
                return Err(LineError::UnknownField);
            }
            match self.peek() {
                Some(b',') => self.pos += 1,
                Some(b'}') => {
                    self.pos += 1;
                    return Ok(out);
                }
                _ => return Err(LineError::Syntax),
            }
        }
    }
}

fn take<'a, 'b>(obj: &'b [(&'a str, Value<'a>)], key: &str) -> Result<&'b Value<'a>, LineError> {
    obj.iter()
        .find(|(k, _)| *k == key)
        .map(|(_, v)| v)
        .ok_or(LineError::MissingField)
}

/// Every key of `obj` must be in `allowed`.
fn only(obj: &[(&str, Value<'_>)], allowed: &[&str]) -> Result<(), LineError> {
    if obj.iter().all(|(k, _)| allowed.contains(k)) {
        Ok(())
    } else {
        Err(LineError::UnknownField)
    }
}

/// Parse one line. `line` has no line end.
///
/// # Errors
/// [`LineError`] for any breach of the schema.
pub fn parse_reader_line(line: &[u8]) -> Result<ReaderMessage, LineError> {
    if line.len() > MAX_LINE_LEN {
        return Err(LineError::TooLong);
    }
    let text = core::str::from_utf8(line).map_err(|_| LineError::NotText)?;
    if text.contains(['\n', '\r']) {
        return Err(LineError::NotText);
    }
    let mut cur = Cursor { text, pos: 0 };
    let obj = cur.object(0)?;
    if cur.pos != text.len() {
        return Err(LineError::Syntax);
    }
    match take(&obj, "v")? {
        Value::Int(PROTOCOL_VERSION) => {}
        Value::Int(_) => return Err(LineError::UnknownVersion),
        _ => return Err(LineError::BadValue),
    }
    if !matches!(take(&obj, "t")?, Value::Int(_)) {
        return Err(LineError::BadValue);
    }
    let Value::Str(kind) = take(&obj, "kind")? else {
        return Err(LineError::BadValue);
    };
    match *kind {
        "heartbeat" => {
            only(&obj, &["v", "t", "kind"])?;
            Ok(ReaderMessage::Heartbeat)
        }
        "fault" => {
            only(&obj, &["v", "t", "kind", "code"])?;
            let Value::Str(code) = take(&obj, "code")? else {
                return Err(LineError::BadValue);
            };
            Ok(ReaderMessage::Fault(match *code {
                "not_found" => FaultCode::NotFound,
                "busy" => FaultCode::Busy,
                "untested" => FaultCode::Untested,
                "invalid_reply" => FaultCode::InvalidReply,
                "transfer_error" => FaultCode::TransferError,
                "timeout" => FaultCode::Timeout,
                _ => return Err(LineError::BadValue),
            }))
        }
        "snapshot" => {
            // A key named "tested" is an unknown field: the core derives it.
            only(&obj, &["v", "t", "kind", "firmware", "fields"])?;
            let Value::Str(fw) = take(&obj, "firmware")? else {
                return Err(LineError::BadValue);
            };
            let firmware = FirmwareId::parse(fw.as_bytes()).map_err(|_| LineError::BadFirmware)?;
            let Value::Object(fields) = take(&obj, "fields")? else {
                return Err(LineError::BadValue);
            };
            Ok(ReaderMessage::Snapshot {
                snapshot: parse_fields(&firmware, fields)?,
                firmware,
            })
        }
        _ => Err(LineError::UnknownKind),
    }
}

/// The field names in a snapshot's `fields` object, in schema order.
pub const FIELD_KEYS: [&str; 15] = [
    "mute_host",
    "mute_guest",
    "gain_host",
    "gain_guest",
    "enhance_host",
    "enhance_guest",
    "auto_active_host",
    "auto_active_guest",
    "auto_result_host",
    "auto_result_guest",
    "phantom_host",
    "phantom_guest",
    "selection",
    "bt_power",
    "bt_volume",
];

fn to_flag(v: Option<u8>) -> Field<bool> {
    v.map_or(Field::Unknown, |n| Field::Known(n == 1))
}

/// One field value. An unknown value is the literal "unknown", never an
/// absent key. `Ok(None)` is unknown; an out-of-range or mistyped value is
/// an error.
fn raw(
    firmware: &FirmwareId,
    fields: &[(&str, Value<'_>)],
    key: &str,
    id: FieldId,
) -> Result<Option<u8>, LineError> {
    let value = take(fields, key)?;
    if matches!(value, Value::Str("unknown")) {
        return Ok(None);
    }
    let spec = lookup(firmware, id).ok_or(LineError::BadValue)?;
    let n = match (spec.check, value) {
        (Check::Flag | Check::Bit(_), Value::Bool(b)) => u8::from(*b),
        (Check::Max(max), Value::Int(n)) if *n <= u64::from(max) => {
            u8::try_from(*n).map_err(|_| LineError::BadValue)?
        }
        _ => return Err(LineError::BadValue),
    };
    // Untested firmware reports confirmed fields only; anything else is
    // dropped to unknown, whatever the reader said.
    Ok(may_report(firmware, &spec).then_some(n))
}

fn parse_fields(
    firmware: &FirmwareId,
    fields: &[(&str, Value<'_>)],
) -> Result<Snapshot, LineError> {
    only(fields, &FIELD_KEYS)?;
    let flag = |key: &str, id| raw(firmware, fields, key, id).map(to_flag);
    let mic = |m: Mic, names: [&str; 6]| -> Result<MicState, LineError> {
        Ok(MicState {
            mute: flag(names[0], FieldId::Mute(m))?,
            gain_db: raw(firmware, fields, names[1], FieldId::Gain(m))?
                .map_or(Field::Unknown, Field::Known),
            enhance: flag(names[2], FieldId::Enhance(m))?,
            auto_gain_active: flag(names[3], FieldId::AutoGainActive(m))?,
            auto_gain_result: flag(names[4], FieldId::AutoGainResult(m))?,
            phantom: flag(names[5], FieldId::Phantom(m))?,
        })
    };
    let selection = match take(fields, "selection")? {
        Value::Str("host") => lookup_ok(firmware, FieldId::Selection, Mic::Host),
        Value::Str("guest") => lookup_ok(firmware, FieldId::Selection, Mic::Guest),
        Value::Str("unknown") => Field::Unknown,
        _ => return Err(LineError::BadValue),
    };
    Ok(Snapshot {
        mics: [
            mic(
                Mic::Host,
                [
                    "mute_host",
                    "gain_host",
                    "enhance_host",
                    "auto_active_host",
                    "auto_result_host",
                    "phantom_host",
                ],
            )?,
            mic(
                Mic::Guest,
                [
                    "mute_guest",
                    "gain_guest",
                    "enhance_guest",
                    "auto_active_guest",
                    "auto_result_guest",
                    "phantom_guest",
                ],
            )?,
        ],
        selection,
        bluetooth_power: flag("bt_power", FieldId::BluetoothPower)?,
        bluetooth_volume: raw(firmware, fields, "bt_volume", FieldId::BluetoothVolume)?
            .map_or(Field::Unknown, Field::Known),
    })
}

fn lookup_ok(firmware: &FirmwareId, id: FieldId, mic: Mic) -> Field<Mic> {
    match lookup(firmware, id) {
        Some(spec) if may_report(firmware, &spec) => Field::Known(mic),
        _ => Field::Unknown,
    }
}
