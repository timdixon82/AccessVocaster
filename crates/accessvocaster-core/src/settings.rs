//! Settings schema. The core owns ranges and defaults; the front end only
//! stores the JSON text.

use core::fmt;

/// The gain value settles this long before it is announced.
pub const GAIN_SETTLE_MS: u64 = 180;
/// Shortest reminder interval, seconds.
pub const REMINDER_MIN_SECONDS: u32 = 5;
/// Longest reminder interval, seconds.
pub const REMINDER_MAX_SECONDS: u32 = 120;
/// Default reminder interval, seconds.
pub const REMINDER_DEFAULT_SECONDS: u32 = 30;
/// Version written to the settings text.
pub const SCHEMA_VERSION: u32 = 1;
/// Settings text longer than this is refused.
const MAX_JSON_LEN: usize = 4096;
/// Most notified firmware identities stored.
pub const MAX_NOTIFIED: usize = 32;

/// User settings.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Settings {
    /// Speak phrases.
    pub speech: bool,
    /// Play tones.
    pub tones: bool,
    /// Repeat a tone while a microphone stays muted, Host then Guest.
    /// Off by default.
    pub reminder: [bool; 2],
    /// Seconds between reminders, 5 to 120.
    pub reminder_seconds: u32,
    /// Announce gain changes.
    pub announce_gain: bool,
    /// Announce Enhance changes.
    pub announce_enhance: bool,
    /// Announce phantom power changes.
    pub announce_phantom: bool,
    /// Announce Auto Gain start and finish.
    pub announce_autogain: bool,
    /// Announce Bluetooth power and volume changes.
    pub announce_bluetooth: bool,
    /// Untested firmware identities whose notice was already spoken. Stored
    /// as one comma separated text. Only identities of letters, digits,
    /// dots, dashes and underscores are kept, so the text needs no escapes.
    pub notified_firmware: Vec<String>,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            speech: true,
            tones: true,
            reminder: [false, false],
            reminder_seconds: REMINDER_DEFAULT_SECONDS,
            announce_gain: true,
            announce_enhance: true,
            announce_phantom: true,
            announce_autogain: true,
            announce_bluetooth: true,
            notified_firmware: Vec::new(),
        }
    }
}

/// Why settings text was refused. Nothing is applied on error.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SettingsError {
    /// Not a flat JSON object of booleans and whole numbers, or too long.
    Syntax,
    /// A known key holds the wrong kind of value.
    WrongType(String),
    /// A number is outside its range.
    OutOfRange(String),
    /// The schema version is not supported.
    UnsupportedVersion,
}

impl fmt::Display for SettingsError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            SettingsError::Syntax => f.write_str("settings text is not valid"),
            SettingsError::WrongType(k) => write!(f, "wrong kind of value for {k}"),
            SettingsError::OutOfRange(k) => write!(f, "value out of range for {k}"),
            SettingsError::UnsupportedVersion => f.write_str("unsupported settings version"),
        }
    }
}

impl std::error::Error for SettingsError {}

enum Value {
    Bool(bool),
    Number(u64),
    Text(String),
}

/// The one key that holds text.
const TEXT_KEY: &str = "notified_firmware";

/// True when an identity can be stored without escapes.
#[must_use]
pub fn storable_firmware(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 32
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'))
}

impl Settings {
    /// The settings as one JSON object.
    #[must_use]
    pub fn to_json(&self) -> String {
        format!(
            "{{\"version\":{SCHEMA_VERSION},\"speech\":{},\"tones\":{},\"reminder_host\":{},\"reminder_guest\":{},\"reminder_seconds\":{},\"announce_gain\":{},\"announce_enhance\":{},\"announce_phantom\":{},\"announce_autogain\":{},\"announce_bluetooth\":{},\"notified_firmware\":\"{}\"}}",
            self.speech,
            self.tones,
            self.reminder[0],
            self.reminder[1],
            self.reminder_seconds,
            self.announce_gain,
            self.announce_enhance,
            self.announce_phantom,
            self.announce_autogain,
            self.announce_bluetooth,
            self.notified_firmware
                .iter()
                .filter(|id| storable_firmware(id))
                .map(String::as_str)
                .collect::<Vec<_>>()
                .join(",")
        )
    }

    /// Parse settings text on top of `self`. Missing keys keep their
    /// current value and unknown keys are ignored.
    ///
    /// # Errors
    /// [`SettingsError`] for bad syntax, a wrong value kind, a number out of
    /// range or an unsupported version. `self` is not changed.
    pub fn with_json(&self, text: &str) -> Result<Settings, SettingsError> {
        let mut out = self.clone();
        for (key, value) in parse_flat_object(text)? {
            let flag = |v: &Value, key: &str| match v {
                Value::Bool(b) => Ok(*b),
                Value::Number(_) | Value::Text(_) => Err(SettingsError::WrongType(key.to_owned())),
            };
            match key.as_str() {
                "version" => match value {
                    Value::Number(n) if n == u64::from(SCHEMA_VERSION) => {}
                    _ => return Err(SettingsError::UnsupportedVersion),
                },
                "speech" => out.speech = flag(&value, &key)?,
                "tones" => out.tones = flag(&value, &key)?,
                "reminder_host" => out.reminder[0] = flag(&value, &key)?,
                "reminder_guest" => out.reminder[1] = flag(&value, &key)?,
                "announce_gain" => out.announce_gain = flag(&value, &key)?,
                "announce_enhance" => out.announce_enhance = flag(&value, &key)?,
                "announce_phantom" => out.announce_phantom = flag(&value, &key)?,
                "announce_autogain" => out.announce_autogain = flag(&value, &key)?,
                "announce_bluetooth" => out.announce_bluetooth = flag(&value, &key)?,
                "reminder_seconds" => match value {
                    Value::Number(n) => {
                        out.reminder_seconds = u32::try_from(n)
                            .ok()
                            .filter(|s| (REMINDER_MIN_SECONDS..=REMINDER_MAX_SECONDS).contains(s))
                            .ok_or(SettingsError::OutOfRange(key))?;
                    }
                    _ => return Err(SettingsError::WrongType(key)),
                },
                TEXT_KEY => match value {
                    Value::Text(t) => {
                        let mut ids: Vec<String> = Vec::new();
                        for id in t.split(',').filter(|i| !i.is_empty()) {
                            if !storable_firmware(id) {
                                return Err(SettingsError::WrongType(key));
                            }
                            if !ids.iter().any(|i| i == id) {
                                ids.push(id.to_owned());
                            }
                        }
                        if ids.len() > MAX_NOTIFIED {
                            return Err(SettingsError::OutOfRange(key));
                        }
                        out.notified_firmware = ids;
                    }
                    _ => return Err(SettingsError::WrongType(key)),
                },
                _ => {}
            }
        }
        Ok(out)
    }
}

/// Minimal parser for a flat JSON object whose values are booleans or whole
/// numbers. Anything else is a syntax error. No escapes in keys.
fn parse_flat_object(text: &str) -> Result<Vec<(String, Value)>, SettingsError> {
    if text.len() > MAX_JSON_LEN {
        return Err(SettingsError::Syntax);
    }
    let mut chars = text.trim().chars().peekable();
    let skip_ws = |c: &mut std::iter::Peekable<std::str::Chars<'_>>| {
        while c.next_if(|ch| ch.is_ascii_whitespace()).is_some() {}
    };
    if chars.next() != Some('{') {
        return Err(SettingsError::Syntax);
    }
    let mut out = Vec::new();
    skip_ws(&mut chars);
    if chars.next_if_eq(&'}').is_some() {
        return if chars.next().is_none() {
            Ok(out)
        } else {
            Err(SettingsError::Syntax)
        };
    }
    loop {
        skip_ws(&mut chars);
        if chars.next() != Some('"') {
            return Err(SettingsError::Syntax);
        }
        let mut key = String::new();
        loop {
            match chars.next() {
                Some('"') => break,
                Some(c) if c != '\\' && !c.is_control() => key.push(c),
                _ => return Err(SettingsError::Syntax),
            }
        }
        skip_ws(&mut chars);
        if chars.next() != Some(':') {
            return Err(SettingsError::Syntax);
        }
        skip_ws(&mut chars);
        if key == TEXT_KEY && chars.next_if_eq(&'"').is_some() {
            let mut text = String::new();
            loop {
                match chars.next() {
                    Some('"') => break,
                    Some(c) if c != '\\' && !c.is_control() => text.push(c),
                    _ => return Err(SettingsError::Syntax),
                }
            }
            out.push((key, Value::Text(text)));
            skip_ws(&mut chars);
            match chars.next() {
                Some(',') => continue,
                Some('}') if chars.next().is_none() => return Ok(out),
                _ => return Err(SettingsError::Syntax),
            }
        }
        let mut word = String::new();
        while let Some(c) = chars.next_if(char::is_ascii_alphanumeric) {
            word.push(c);
        }
        let value = match word.as_str() {
            "true" => Value::Bool(true),
            "false" => Value::Bool(false),
            w if !w.is_empty() && w.len() <= 10 && w.bytes().all(|b| b.is_ascii_digit()) => {
                Value::Number(w.parse().map_err(|_| SettingsError::Syntax)?)
            }
            _ => return Err(SettingsError::Syntax),
        };
        out.push((key, value));
        skip_ws(&mut chars);
        match chars.next() {
            Some(',') => {}
            Some('}') if chars.next().is_none() => return Ok(out),
            _ => return Err(SettingsError::Syntax),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn defaults_match_the_brief() {
        let s = Settings::default();
        assert_eq!(s.reminder, [false, false]);
        assert_eq!(s.reminder_seconds, 30);
    }

    #[test]
    fn round_trips() {
        let s = Settings {
            reminder: [true, false],
            reminder_seconds: 90,
            tones: false,
            ..Settings::default()
        };
        assert_eq!(Settings::default().with_json(&s.to_json()), Ok(s));
    }

    #[test]
    fn range_type_and_syntax_errors_apply_nothing() {
        let d = Settings::default();
        assert_eq!(
            d.with_json("{\"reminder_seconds\":4}"),
            Err(SettingsError::OutOfRange("reminder_seconds".into()))
        );
        assert!(d.with_json("{\"reminder_seconds\":121}").is_err());
        assert!(d.with_json("{\"reminder_seconds\":5}").is_ok());
        assert!(d.with_json("{\"reminder_seconds\":120}").is_ok());
        assert_eq!(
            d.with_json("{\"speech\":3}"),
            Err(SettingsError::WrongType("speech".into()))
        );
        assert_eq!(
            d.with_json("{\"version\":2}"),
            Err(SettingsError::UnsupportedVersion)
        );
        for bad in [
            "",
            "[]",
            "{",
            "{\"a\":}",
            "{\"a\":\"x\"}",
            "{\"a\":true} x",
            "{,}",
        ] {
            assert_eq!(d.with_json(bad), Err(SettingsError::Syntax), "{bad}");
        }
        assert_eq!(d.with_json(&" ".repeat(5000)), Err(SettingsError::Syntax));
    }

    #[test]
    fn notified_firmware_round_trips_and_rejects_bad_text() {
        let s = Settings {
            notified_firmware: vec!["1770".into(), "1771".into()],
            ..Settings::default()
        };
        assert!(s.to_json().contains("\"notified_firmware\":\"1770,1771\""));
        assert_eq!(Settings::default().with_json(&s.to_json()), Ok(s));
        let d = Settings::default();
        assert_eq!(
            d.with_json("{\"notified_firmware\":\"a b\"}"),
            Err(SettingsError::WrongType("notified_firmware".into()))
        );
        assert_eq!(
            d.with_json("{\"notified_firmware\":5}"),
            Err(SettingsError::WrongType("notified_firmware".into()))
        );
        assert_eq!(
            d.with_json("{\"other\":\"x\"}"),
            Err(SettingsError::Syntax),
            "text is allowed for one key only"
        );
        let many = (0..33).map(|n| n.to_string()).collect::<Vec<_>>().join(",");
        assert_eq!(
            d.with_json(&format!("{{\"notified_firmware\":\"{many}\"}}")),
            Err(SettingsError::OutOfRange("notified_firmware".into()))
        );
    }

    #[test]
    fn unknown_keys_are_ignored_and_missing_keys_keep_values() {
        let base = Settings {
            speech: false,
            ..Settings::default()
        };
        let s = base.with_json("{\"future\":7,\"tones\":false}").unwrap();
        assert!(!s.speech && !s.tones);
        assert_eq!(base.with_json("{}"), Ok(base));
    }
}
