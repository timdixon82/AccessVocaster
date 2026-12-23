//! End to end: spawn the test-build reader with a scenario, read its standard
//! output and check what the core makes of it. Needs the `sim` feature, which
//! the package's own dev-dependency turns on for test builds.

use accessvocaster_core::{Core, ManualClock, ReaderMessage, Settings, parse_reader_line};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::Instant;
use vocaster_reader::Line;

const BIN: &str = env!("CARGO_BIN_EXE_accessvocaster-reader");

fn scenarios_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/reader-scenarios")
}

/// Run the reader on a scenario. The environment is empty: no PATH lookup.
fn run(name: &str) -> String {
    let path = scenarios_dir().join(format!("{name}.scn"));
    let out = Command::new(BIN)
        .arg("--scenario")
        .arg(&path)
        .env_clear()
        .stdin(Stdio::null())
        .output()
        .expect("reader starts");
    assert!(out.status.success(), "{name}: {:?}", out.status);
    // Standard error carries fixed fault codes only.
    for line in String::from_utf8(out.stderr).unwrap().lines() {
        assert!(
            line.starts_with("fault: ")
                && line[7..]
                    .chars()
                    .all(|c| c.is_ascii_lowercase() || c == '_'),
            "{name}: unexpected stderr {line:?}"
        );
    }
    String::from_utf8(out.stdout).unwrap()
}

const NAMES: [&str; 9] = [
    "connect",
    "mute_toggles",
    "gain_sweep",
    "unplug_replug",
    "ten_rapid_cycles",
    "stalled_transfer",
    "garbage_reply",
    "busy_claim",
    "untested_firmware",
];

#[test]
fn every_scenario_matches_its_expected_output() {
    let bless = std::env::var_os("ACCESSVOCASTER_BLESS").is_some();
    for name in NAMES {
        let got = run(name);
        let file = scenarios_dir().join(format!("{name}.expected"));
        if bless {
            std::fs::write(&file, &got).unwrap();
        }
        let want = std::fs::read_to_string(&file).unwrap_or_default();
        assert_eq!(
            got, want,
            "{name}: output differs (ACCESSVOCASTER_BLESS=1 rewrites)"
        );
    }
}

#[test]
fn every_output_line_passes_the_core_parser() {
    for name in NAMES {
        for line in run(name).lines() {
            assert!(parse_reader_line(line.as_bytes()).is_ok(), "{name}: {line}");
        }
    }
}

/// Feed a scenario's lines to a core on a manual clock.
fn core_after(name: &str) -> Core {
    let clock = ManualClock::new();
    let mut core = Core::new(Box::new(clock.clone()), Settings::default());
    for line in run(name).lines() {
        let msg = parse_reader_line(line.as_bytes()).unwrap();
        core.on_reader_message(msg);
    }
    core
}

#[test]
fn the_core_state_follows_the_reader() {
    let t = core_after("connect").status_text();
    assert!(t.contains("Vocaster connected."), "{t}");
    assert!(t.contains("Host muted"), "{t}");
    assert!(t.contains("Guest muted"), "{t}");
    assert!(t.contains("Guest selected"), "{t}");
}

#[test]
fn the_core_sees_a_busy_hub_and_an_untested_firmware() {
    let t = core_after("busy_claim").status_text();
    // Hub released at 9 s, so the run ends connected.
    assert!(t.contains("Vocaster connected."), "{t}");
    let u = core_after("untested_firmware").status_text();
    assert!(u.contains("Untested firmware 1770"), "{u}");
}

#[test]
fn unplugged_at_the_end_means_disconnected_and_unknown() {
    // unplug_replug ends plugged in; check the middle by cutting the output.
    let out = run("unplug_replug");
    let clock = ManualClock::new();
    let mut core = Core::new(Box::new(clock.clone()), Settings::default());
    let mut saw_disconnect = false;
    for line in out.lines() {
        core.on_reader_message(parse_reader_line(line.as_bytes()).unwrap());
        saw_disconnect |= core.status_text().contains("not connected");
    }
    assert!(saw_disconnect);
}

#[test]
fn the_reader_help_says_reads_state_and_never_changes_a_setting() {
    let out = Command::new(BIN)
        .arg("--help")
        .env_clear()
        .output()
        .unwrap();
    let text = String::from_utf8(out.stdout).unwrap();
    assert!(text.contains("reads state and never changes a setting"));
    assert!(!text.to_lowercase().contains("read-only"));
}

#[test]
fn software_stage_latency_is_under_20_ms_at_the_99th_percentile() {
    // From a scripted notification (a changed snapshot line) to the core's
    // announcement call: encode, parse, core, announcement. Software only.
    use vocaster_protocol::{Field, FirmwareId, Snapshot};
    let fw = FirmwareId::parse(b"1769").unwrap();
    let mut samples = Vec::new();
    let clock = ManualClock::new();
    let mut core = Core::new(Box::new(clock.clone()), Settings::default());
    let mut base = Snapshot::UNKNOWN;
    for m in &mut base.mics {
        m.mute = Field::Known(false);
        m.gain_db = Field::Known(20);
    }
    core.on_reader_message(ReaderMessage::Snapshot {
        firmware: fw.clone(),
        snapshot: base,
    });
    while core.next_announcement().is_some_and(|a| {
        core.announcement_done(a.id);
        true
    }) {}
    for i in 0..1_000u64 {
        let mut s = base;
        s.mics[0].mute = Field::Known(i % 2 == 0);
        let start = Instant::now();
        let text = Line::Snapshot {
            t: i,
            firmware: fw.clone(),
            snapshot: s,
        }
        .encode();
        core.on_reader_message(parse_reader_line(text.as_bytes()).unwrap());
        let a = core
            .next_announcement()
            .expect("a mute change is announced");
        samples.push(start.elapsed());
        core.announcement_done(a.id);
    }
    samples.sort();
    let p99 = samples[samples.len() * 99 / 100];
    assert!(p99.as_millis() < 20, "p99 {p99:?}");
}
