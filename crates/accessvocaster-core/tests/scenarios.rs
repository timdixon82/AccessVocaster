//! Replay `fixtures/scenarios/*.scn` in the core with a virtual clock.
//! No real USB and no audio.

mod common;
use accessvocaster_core::{FaultCode, OutputState, ReaderMessage};
use common::Rig;
use std::fmt::Write as _;
use std::path::PathBuf;
use vocaster_protocol::{Field, FirmwareId, Mic, Snapshot};

fn dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/scenarios")
}

fn flags(v: &str) -> [Field<bool>; 2] {
    let one = |s: &str| match s {
        "1" => Field::Known(true),
        "0" => Field::Known(false),
        _ => Field::Unknown,
    };
    let mut it = v.split(',');
    [one(it.next().unwrap_or("x")), one(it.next().unwrap_or("x"))]
}

fn numbers(v: &str) -> [Field<u8>; 2] {
    let one = |s: &str| s.parse().map_or(Field::Unknown, Field::Known);
    let mut it = v.split(',');
    [one(it.next().unwrap_or("x")), one(it.next().unwrap_or("x"))]
}

fn parse_snapshot(args: &[(&str, &str)]) -> (String, bool, Snapshot) {
    let (mut fw, mut tested, mut s) = (String::new(), false, Snapshot::UNKNOWN);
    for &(k, v) in args {
        match k {
            "fw" => fw = v.to_owned(),
            "tested" => tested = v == "1",
            "mute" | "enhance" | "auto" | "phantom" => {
                for (i, f) in flags(v).into_iter().enumerate() {
                    let m = &mut s.mics[i];
                    match k {
                        "mute" => m.mute = f,
                        "enhance" => m.enhance = f,
                        "auto" => m.auto_gain_active = f,
                        _ => m.phantom = f,
                    }
                }
            }
            "gain" => {
                for (i, f) in numbers(v).into_iter().enumerate() {
                    s.mics[i].gain_db = f;
                }
            }
            "selection" => {
                s.selection = match v {
                    "host" => Field::Known(Mic::Host),
                    "guest" => Field::Known(Mic::Guest),
                    _ => Field::Unknown,
                }
            }
            other => panic!("unknown snapshot key {other}"),
        }
    }
    (fw, tested, s)
}

fn replay(text: &str) -> String {
    let mut rig = Rig::new();
    let mut out = String::new();
    let mut now = 0u64;
    for line in text
        .lines()
        .filter(|l| !l.trim().is_empty() && !l.starts_with('#'))
    {
        let mut parts = line.split_whitespace();
        let t: u64 = parts.next().unwrap().parse().unwrap();
        let kind = parts.next().unwrap();
        let args: Vec<(&str, &str)> = parts.filter_map(|p| p.split_once('=')).collect();
        // Tick every 100 ms up to this event, so timers run.
        while now + 100 < t {
            now += 100;
            rig.clock.set(now);
            rig.core.tick();
            record(&mut rig, now, &mut out);
        }
        now = t;
        rig.clock.set(t);
        match kind {
            "snapshot" => {
                let (fw, tested, snapshot) = parse_snapshot(&args);
                rig.core.on_reader_message(ReaderMessage::Snapshot {
                    firmware: FirmwareId::parse(fw.as_bytes()).unwrap(),
                    tested,
                    snapshot,
                });
            }
            "fault" => rig.fault(match args[0].1 {
                "not_found" => FaultCode::NotFound,
                "busy" => FaultCode::Busy,
                "untested" => FaultCode::Untested,
                "invalid_reply" => FaultCode::InvalidReply,
                "transfer_error" => FaultCode::TransferError,
                "timeout" => FaultCode::Timeout,
                other => panic!("unknown fault {other}"),
            }),
            "heartbeat" => rig.core.on_reader_message(ReaderMessage::Heartbeat),
            "sleep" => rig.core.on_sleep(),
            "wake" => rig.core.on_wake(),
            "output" => rig.core.on_output_state(if args[0].1 == "lost" {
                OutputState::Lost
            } else {
                OutputState::Available
            }),
            other => panic!("unknown kind {other}"),
        }
        rig.core.tick();
        record(&mut rig, t, &mut out);
    }
    out
}

fn record(rig: &mut Rig, t: u64, out: &mut String) {
    for a in rig.drain() {
        writeln!(out, "{t} {:?} {}", a.tone, a.text).unwrap();
    }
}

#[test]
fn scenarios_replay_to_the_expected_announcements() {
    let bless = std::env::var_os("ACCESSVOCASTER_BLESS").is_some();
    let mut count = 0;
    let mut files: Vec<_> = std::fs::read_dir(dir())
        .unwrap()
        .map(|e| e.unwrap().path())
        .filter(|p| p.extension().is_some_and(|e| e == "scn"))
        .collect();
    files.sort();
    for path in files {
        let actual = replay(&std::fs::read_to_string(&path).unwrap());
        let expected_path = path.with_extension("expected");
        if bless {
            std::fs::write(&expected_path, &actual).unwrap();
        }
        // A Windows checkout may turn line endings into CRLF.
        let expected = std::fs::read_to_string(&expected_path)
            .unwrap_or_default()
            .replace("\r\n", "\n");
        assert_eq!(actual, expected, "{}", path.display());
        count += 1;
    }
    assert!(count >= 5, "scenario files missing");
}
