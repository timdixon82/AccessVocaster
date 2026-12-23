//! Settings schema. The core owns ranges and defaults; the front end only
//! stores the JSON text.

use core::fmt;

use vocaster_protocol::Mic;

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
/// Speech rate as a percent of the normal rate, in steps of five.
pub const RATE_MIN_PERCENT: u32 = 50;
/// Fastest speech rate, percent.
pub const RATE_MAX_PERCENT: u32 = 200;
/// Longest voice identifier, bytes.
const MAX_VOICE_LEN: usize = 200;
/// Longest output device identifier, bytes.
const MAX_OUTPUT_LEN: usize = 256;

/// Modifier bits of a global hotkey. The front end maps its own keys to these.
pub const MOD_COMMAND: u8 = 1;
/// Shift.
pub const MOD_SHIFT: u8 = 2;
/// Control.
pub const MOD_CONTROL: u8 = 4;
/// Option or Alt.
pub const MOD_OPTION: u8 = 8;

/// A global hotkey: a key code and modifiers. Unset is `None` in settings.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Hotkey {
    /// The key code of the front end's platform.
    pub code: u16,
    /// `MOD_*` bits.
    pub mods: u8,
}

impl Hotkey {
    /// True when the combination is allowed. It needs Command, Control or
    /// Option (so it is never a single character, WCAG 2.1.4), and never
    /// Control and Option together, which is the VoiceOver key.
    #[must_use]
    pub fn allowed(self) -> bool {
        self.mods <= 15
            && self.mods & (MOD_COMMAND | MOD_CONTROL | MOD_OPTION) != 0
            && self.mods & (MOD_CONTROL | MOD_OPTION) != (MOD_CONTROL | MOD_OPTION)
    }

    /// One whole number: modifiers above the 16 bit key code. Never zero.
    #[must_use]
    pub fn encode(self) -> u32 {
        (u32::from(self.mods) << 16) | u32::from(self.code)
    }

    /// The reverse of [`Hotkey::encode`]; zero means unset.
    #[must_use]
    pub fn decode(n: u32) -> Option<Hotkey> {
        if n == 0 {
            return None;
        }
        let key = Hotkey {
            code: (n & 0xFFFF) as u16,
            mods: u8::try_from(n >> 16).ok()?,
        };
        key.allowed().then_some(key)
    }
}

/// The three hotkey actions, in the order of `Settings::hotkeys`.
pub const HOTKEY_KEYS: [&str; 3] = ["hotkey_speak_status", "hotkey_reminder", "hotkey_silence"];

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
    /// Announce Host gain (needs `announce_gain`).
    pub announce_gain_host: bool,
    /// Announce Guest gain (needs `announce_gain`).
    pub announce_gain_guest: bool,
    /// Announce mute and unmute changes.
    pub announce_mute: bool,
    /// Announce which microphone is selected.
    pub announce_selection: bool,
    /// Announce connection changes.
    pub announce_connection: bool,
    /// Play the muted reminder tone (needs a `reminder` flag too).
    pub announce_reminder: bool,
    /// Speech voice identifier. Empty means the system default.
    pub voice: String,
    /// Speech rate, percent of normal, 50 to 200 in steps of five.
    pub rate_percent: u32,
    /// Speech volume, percent. The front end holds the top at a safe cap.
    pub speech_volume: u32,
    /// Tone volume, percent. The front end holds the top at a safe cap.
    pub tone_volume: u32,
    /// The welcome window was shown once.
    pub welcome_seen: bool,
    /// The chosen output device identifier. Empty means none chosen.
    pub output_uid: String,
    /// Global hotkeys: Speak status, Reminder on or off, Silence for now.
    /// All unset by default.
    pub hotkeys: [Option<Hotkey>; 3],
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
            announce_gain_host: true,
            announce_gain_guest: true,
            announce_mute: true,
            announce_selection: true,
            announce_connection: true,
            announce_reminder: true,
            voice: String::new(),
            rate_percent: 100,
            speech_volume: 100,
            tone_volume: 100,
            welcome_seen: false,
            output_uid: String::new(),
            hotkeys: [None; 3],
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

/// The one key that holds plain firmware text (no escapes).
const TEXT_KEY: &str = "notified_firmware";
/// Keys that hold free text, with `\"` and `\\` escapes.
const FREE_TEXT_KEYS: [&str; 2] = ["voice", "output_uid"];

fn is_text_key(key: &str) -> bool {
    key == TEXT_KEY || FREE_TEXT_KEYS.contains(&key)
}

fn escape(text: &str) -> String {
    text.replace('\\', "\\\\").replace('"', "\\\"")
}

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
    /// True when gain changes of this microphone are announced.
    #[must_use]
    pub fn gain_wanted(&self, mic: Mic) -> bool {
        self.announce_gain
            && match mic {
                Mic::Host => self.announce_gain_host,
                Mic::Guest => self.announce_gain_guest,
            }
    }

    /// The settings as one JSON object.
    #[must_use]
    pub fn to_json(&self) -> String {
        let hotkey = |k: Option<Hotkey>| k.map_or(0, Hotkey::encode);
        format!(
            "{{\"version\":{SCHEMA_VERSION},\"speech\":{},\"tones\":{},\"reminder_host\":{},\"reminder_guest\":{},\"reminder_seconds\":{},\"announce_gain\":{},\"announce_gain_host\":{},\"announce_gain_guest\":{},\"announce_mute\":{},\"announce_selection\":{},\"announce_connection\":{},\"announce_reminder\":{},\"announce_enhance\":{},\"announce_phantom\":{},\"announce_autogain\":{},\"announce_bluetooth\":{},\"voice\":\"{}\",\"rate_percent\":{},\"speech_volume\":{},\"tone_volume\":{},\"welcome_seen\":{},\"output_uid\":\"{}\",\"{}\":{},\"{}\":{},\"{}\":{},\"notified_firmware\":\"{}\"}}",
            self.speech,
            self.tones,
            self.reminder[0],
            self.reminder[1],
            self.reminder_seconds,
            self.announce_gain,
            self.announce_gain_host,
            self.announce_gain_guest,
            self.announce_mute,
            self.announce_selection,
            self.announce_connection,
            self.announce_reminder,
            self.announce_enhance,
            self.announce_phantom,
            self.announce_autogain,
            self.announce_bluetooth,
            escape(&self.voice),
            self.rate_percent,
            self.speech_volume,
            self.tone_volume,
            self.welcome_seen,
            escape(&self.output_uid),
            HOTKEY_KEYS[0],
            hotkey(self.hotkeys[0]),
            HOTKEY_KEYS[1],
            hotkey(self.hotkeys[1]),
            HOTKEY_KEYS[2],
            hotkey(self.hotkeys[2]),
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
                "announce_gain_host" => out.announce_gain_host = flag(&value, &key)?,
                "announce_gain_guest" => out.announce_gain_guest = flag(&value, &key)?,
                "announce_mute" => out.announce_mute = flag(&value, &key)?,
                "announce_selection" => out.announce_selection = flag(&value, &key)?,
                "announce_connection" => out.announce_connection = flag(&value, &key)?,
                "announce_reminder" => out.announce_reminder = flag(&value, &key)?,
                "welcome_seen" => out.welcome_seen = flag(&value, &key)?,
                "voice" => out.voice = free_text(value, key, MAX_VOICE_LEN)?,
                "output_uid" => out.output_uid = free_text(value, key, MAX_OUTPUT_LEN)?,
                "rate_percent" => {
                    out.rate_percent = number(value, key, RATE_MIN_PERCENT, RATE_MAX_PERCENT, 5)?;
                }
                "speech_volume" => out.speech_volume = number(value, key, 0, 100, 1)?,
                "tone_volume" => out.tone_volume = number(value, key, 0, 100, 1)?,
                k if HOTKEY_KEYS.contains(&k) => {
                    let slot = HOTKEY_KEYS.iter().position(|h| *h == k).unwrap_or(0);
                    let Value::Number(n) = value else {
                        return Err(SettingsError::WrongType(key));
                    };
                    let n = u32::try_from(n).map_err(|_| SettingsError::OutOfRange(key.clone()))?;
                    out.hotkeys[slot] = match Hotkey::decode(n) {
                        Some(k) => Some(k),
                        None if n == 0 => None,
                        None => return Err(SettingsError::OutOfRange(key)),
                    };
                }
                "announce_enhance" => out.announce_enhance = flag(&value, &key)?,
                "announce_phantom" => out.announce_phantom = flag(&value, &key)?,
                "announce_autogain" => out.announce_autogain = flag(&value, &key)?,
                "announce_bluetooth" => out.announce_bluetooth = flag(&value, &key)?,
                "reminder_seconds" => {
                    out.reminder_seconds =
                        number(value, key, REMINDER_MIN_SECONDS, REMINDER_MAX_SECONDS, 1)?;
                }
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
        for (i, a) in out.hotkeys.iter().enumerate() {
            if a.is_some() && out.hotkeys[i + 1..].contains(a) {
                return Err(SettingsError::OutOfRange(HOTKEY_KEYS[i].to_owned()));
            }
        }
        Ok(out)
    }
}

/// A whole number in `min..=max` that is a multiple of `step` from `min`.
fn number(value: Value, key: String, min: u32, max: u32, step: u32) -> Result<u32, SettingsError> {
    let Value::Number(n) = value else {
        return Err(SettingsError::WrongType(key));
    };
    u32::try_from(n)
        .ok()
        .filter(|v| (min..=max).contains(v) && (v - min).is_multiple_of(step))
        .ok_or(SettingsError::OutOfRange(key))
}

/// Free text of at most `max` bytes.
fn free_text(value: Value, key: String, max: usize) -> Result<String, SettingsError> {
    match value {
        Value::Text(t) if t.len() <= max => Ok(t),
        Value::Text(_) => Err(SettingsError::OutOfRange(key)),
        _ => Err(SettingsError::WrongType(key)),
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
        if is_text_key(&key) && chars.next_if_eq(&'"').is_some() {
            let mut text = String::new();
            loop {
                match chars.next() {
                    Some('"') => break,
                    // Only a quote, a backslash and a slash are escaped.
                    Some('\\') if key != TEXT_KEY => match chars.next() {
                        Some(c @ ('"' | '\\' | '/')) => text.push(c),
                        _ => return Err(SettingsError::Syntax),
                    },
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

    #[test]
    fn new_defaults() {
        let s = Settings::default();
        assert_eq!(s.hotkeys, [None; 3], "hotkeys are unset by default (Q23)");
        assert_eq!(
            (s.rate_percent, s.speech_volume, s.tone_volume),
            (100, 100, 100)
        );
        assert!(s.voice.is_empty() && s.output_uid.is_empty());
        assert!(s.announce_mute && s.announce_selection && s.announce_connection);
        assert!(s.announce_gain_host && s.announce_gain_guest && s.announce_reminder);
        assert!(!s.welcome_seen);
    }

    #[test]
    fn new_fields_round_trip_with_escapes() {
        let s = Settings {
            voice: "com.apple.voice.compact.en-GB.Daniel".into(),
            output_uid: "USB:Dev \"A\" \\ B/1,2 \u{2019}s".into(),
            rate_percent: 135,
            speech_volume: 40,
            tone_volume: 0,
            announce_gain_guest: false,
            welcome_seen: true,
            hotkeys: [
                Some(Hotkey {
                    code: 1,
                    mods: MOD_COMMAND | MOD_SHIFT,
                }),
                None,
                Some(Hotkey {
                    code: 0,
                    mods: MOD_CONTROL,
                }),
            ],
            ..Settings::default()
        };
        assert_eq!(Settings::default().with_json(&s.to_json()), Ok(s));
    }

    #[test]
    fn swift_style_escapes_are_read() {
        let d = Settings::default();
        let s = d.with_json("{\"output_uid\":\"a\\/b\\\"c\"}").unwrap();
        assert_eq!(s.output_uid, "a/b\"c");
        assert_eq!(
            d.with_json("{\"voice\":\"a\\u0041\"}"),
            Err(SettingsError::Syntax)
        );
        assert_eq!(
            d.with_json("{\"voice\":\"a\nb\"}"),
            Err(SettingsError::Syntax)
        );
    }

    #[test]
    fn rate_steps_and_volume_ranges() {
        let d = Settings::default();
        assert!(d.with_json("{\"rate_percent\":50}").is_ok());
        assert!(d.with_json("{\"rate_percent\":200}").is_ok());
        for bad in ["45", "52", "205", "0"] {
            assert_eq!(
                d.with_json(&format!("{{\"rate_percent\":{bad}}}")),
                Err(SettingsError::OutOfRange("rate_percent".into())),
                "{bad}"
            );
        }
        assert!(
            d.with_json("{\"speech_volume\":100,\"tone_volume\":0}")
                .is_ok()
        );
        assert!(d.with_json("{\"speech_volume\":101}").is_err());
        assert!(d.with_json("{\"voice\":5}").is_err());
        let long = "a".repeat(201);
        assert!(d.with_json(&format!("{{\"voice\":\"{long}\"}}")).is_err());
    }

    #[test]
    fn hotkey_rules() {
        let ok = |mods| Hotkey { code: 9, mods }.allowed();
        assert!(ok(MOD_COMMAND) && ok(MOD_CONTROL | MOD_SHIFT) && ok(MOD_OPTION | MOD_COMMAND));
        assert!(!ok(0), "a plain character is not allowed (2.1.4)");
        assert!(!ok(MOD_SHIFT), "shift alone is a capital letter");
        assert!(!ok(MOD_CONTROL | MOD_OPTION), "the VoiceOver key");
        assert!(!ok(MOD_CONTROL | MOD_OPTION | MOD_COMMAND));
        assert!(!ok(16));
        let k = Hotkey {
            code: 0,
            mods: MOD_COMMAND,
        };
        assert_eq!(Hotkey::decode(k.encode()), Some(k), "key code 0 survives");
        assert_eq!(Hotkey::decode(0), None);
        let d = Settings::default();
        let vo = Hotkey {
            code: 5,
            mods: MOD_CONTROL | MOD_OPTION,
        }
        .encode();
        assert_eq!(
            d.with_json(&format!("{{\"hotkey_silence\":{vo}}}")),
            Err(SettingsError::OutOfRange("hotkey_silence".into()))
        );
        let a = Hotkey {
            code: 5,
            mods: MOD_COMMAND,
        }
        .encode();
        assert!(
            d.with_json(&format!("{{\"hotkey_speak_status\":{a}}}"))
                .is_ok()
        );
        assert_eq!(
            d.with_json(&format!(
                "{{\"hotkey_speak_status\":{a},\"hotkey_reminder\":{a}}}"
            )),
            Err(SettingsError::OutOfRange("hotkey_speak_status".into())),
            "two actions cannot share a key"
        );
        let set = d
            .with_json(&format!("{{\"hotkey_reminder\":{a}}}"))
            .unwrap();
        assert_eq!(
            set.with_json("{\"hotkey_reminder\":0}").unwrap().hotkeys,
            [None; 3]
        );
    }

    #[test]
    fn gain_toggles() {
        let s = Settings {
            announce_gain_guest: false,
            ..Settings::default()
        };
        assert!(s.gain_wanted(Mic::Host) && !s.gain_wanted(Mic::Guest));
        let off = Settings {
            announce_gain: false,
            ..Settings::default()
        };
        assert!(!off.gain_wanted(Mic::Host));
    }
}
