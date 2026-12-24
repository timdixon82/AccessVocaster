//! The reader state machine against the simulated transport and a virtual
//! clock. No USB hardware is touched.

use vocaster_protocol::{Field, RegisterId};
use vocaster_reader::{BUSY_BACKOFF_MS, Fault, Line, POLL_MS, Reader, SimClock, State};
use vocaster_transport::SimTransport;
use vocaster_transport::sim::{Action, Call, SimHandle};

fn rig(scenario: &str) -> (Reader<SimTransport, SimClock>, SimHandle) {
    let t = SimTransport::from_scenario(scenario).unwrap();
    let h = t.handle();
    (Reader::new(t, SimClock(h.clone())), h)
}

fn run(r: &mut Reader<SimTransport, SimClock>, h: &SimHandle, until: u64) -> Vec<Line> {
    let mut lines = Vec::new();
    while h.now_ms() < until {
        r.step(&mut |l| lines.push(l));
    }
    lines
}

fn faults(lines: &[Line]) -> Vec<(u64, Fault)> {
    lines
        .iter()
        .filter_map(|l| match l {
            Line::Fault { t, code } => Some((*t, *code)),
            _ => None,
        })
        .collect()
}

fn snapshots(lines: &[Line]) -> Vec<(u64, &vocaster_protocol::Snapshot)> {
    lines
        .iter()
        .filter_map(|l| match l {
            Line::Snapshot { t, snapshot, .. } => Some((*t, snapshot)),
            _ => None,
        })
        .collect()
}

#[test]
fn connect_gives_one_full_snapshot_then_only_changes() {
    let (mut r, h) = rig("0 plug\n1000 mute=1,0\n");
    let lines = run(&mut r, &h, 3_000);
    let s = snapshots(&lines);
    assert_eq!(s.len(), 2, "full snapshot after open, then one change");
    assert_eq!(s[0].1.mics[0].mute, Field::Known(false));
    assert_eq!(s[1].1.mics[0].mute, Field::Known(true));
    assert_eq!(r.state(), State::Running);
}

#[test]
fn a_change_is_seen_within_one_poll_period_plus_read_time() {
    let (mut r, h) = rig("0 plug\n1000 mute=1,0\n");
    let lines = run(&mut r, &h, 2_000);
    let s = snapshots(&lines);
    let seen = s[1].0;
    assert!(
        (1_000..=1_000 + POLL_MS + 15).contains(&seen),
        "seen at {seen} ms"
    );
}

#[test]
fn a_heartbeat_arrives_at_least_every_second() {
    let (mut r, h) = rig("0 plug\n");
    let lines = run(&mut r, &h, 10_000);
    let mut last = 0;
    for l in &lines {
        let t = match l {
            Line::Snapshot { t, .. } | Line::Heartbeat { t } | Line::Fault { t, .. } => *t,
        };
        assert!(t - last <= 1_050, "gap before {t} ms");
        last = t;
    }
    assert!(last >= 9_000);
}

#[test]
fn unplug_reports_a_fault_then_not_found_and_replug_reconnects() {
    let (mut r, h) = rig("0 plug\n2000 unplug\n4500 plug\n");
    let lines = run(&mut r, &h, 8_000);
    let f = faults(&lines);
    assert!(f.iter().any(|(_, c)| *c == Fault::NotFound), "{f:?}");
    assert!(snapshots(&lines).len() >= 2, "snapshot again after replug");
    assert_eq!(r.state(), State::Running);
    assert_eq!(h.max_open(), 1);
    assert!(h.is_open());
}

#[test]
fn ten_rapid_cycles_leave_no_leaked_handle_and_no_duplicate_reader() {
    let text = std::fs::read_to_string(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../fixtures/reader-scenarios/ten_rapid_cycles.scn"
    ))
    .unwrap();
    let (mut r, h) = rig(&text);
    run(&mut r, &h, 8_000);
    assert_eq!(h.max_open(), 1, "never two handles at once");
    assert!(h.opens() >= 5, "opens: {}", h.opens());
    assert!(h.is_open());
    assert_eq!(
        h.opens(),
        h.closes() + 1,
        "every earlier handle was released"
    );
    // Unplugged at the end: nothing stays open.
    h.apply(Action::Unplug);
    for _ in 0..50 {
        r.step(&mut |_| {});
    }
    assert!(!h.is_open());
    assert_eq!(h.opens(), h.closes());
}

#[test]
fn a_stalled_transfer_times_out_and_the_reader_recovers() {
    let (mut r, h) = rig("0 plug\n1000 stall=1\n2500 stall=0\n");
    let lines = run(&mut r, &h, 6_000);
    let f = faults(&lines);
    assert!(f.iter().any(|(_, c)| *c == Fault::Timeout), "{f:?}");
    assert_eq!(r.state(), State::Running);
    assert_eq!(h.max_open(), 1);
}

#[test]
fn a_stalled_exchange_never_outlasts_the_supervisor_watchdog() {
    let (mut r, h) = rig("0 plug\n1000 stall=1\n5000 stall=0\n");
    let mut longest_step = 0;
    let mut stamps: Vec<u64> = Vec::new();
    while h.now_ms() < 9_000 {
        let before = h.now_ms();
        r.step(&mut |l| {
            stamps.push(match l {
                Line::Heartbeat { t } | Line::Fault { t, .. } | Line::Snapshot { t, .. } => t,
            });
        });
        longest_step = longest_step.max(h.now_ms() - before);
    }
    assert!(longest_step <= 1_000, "one step took {longest_step} ms");
    // The supervisor restarts the reader when no line arrives for the
    // watchdog period. Check every gap, including the one up to the end.
    let mut last = 0;
    for t in stamps.iter().copied().chain([h.now_ms()]) {
        assert!(
            t - last < accessvocaster_core::SUPERVISOR_WATCHDOG_MS,
            "gap {last} to {t}"
        );
        last = t;
    }
}

#[test]
fn garbage_replies_make_fields_unknown_without_announcing_and_then_stop_reads() {
    let (mut r, h) = rig("0 plug\n1000 garbage=1\n1500 garbage=0\n");
    let lines = run(&mut r, &h, 3_000);
    // The connection stays up: garbage is dropped, not announced. Exactly one
    // invalid_reply fault marks the registers being disabled.
    let f = faults(&lines);
    assert_eq!(
        f.iter().filter(|(_, c)| *c == Fault::InvalidReply).count(),
        1,
        "{f:?}"
    );
    assert_eq!(f.len(), 1, "{f:?}");
    assert_eq!(r.state(), State::Running);
    let s = snapshots(&lines);
    assert!(s.len() >= 2);
    // While garbage flows every register is unknown.
    assert!(s.iter().any(|(_, s)| s.mics[0].mute == Field::Unknown));
    // After three bad replies in a row each register stops being read.
    let last = s.last().unwrap().1;
    assert_eq!(last.mics[0].mute, Field::Unknown);
}

#[test]
fn busy_backs_off_one_two_five_then_every_five_seconds() {
    assert_eq!(BUSY_BACKOFF_MS, [1_000, 2_000, 5_000]);
    let (mut r, h) = rig("0 busy=1\n0 plug\n");
    let lines = run(&mut r, &h, 20_000);
    assert_eq!(r.state(), State::Busy);
    // One busy fault, then quiet (heartbeats only).
    assert_eq!(faults(&lines), vec![(faults(&lines)[0].0, Fault::Busy)]);
    // Attempts: the claim is refused, so the device is never opened.
    assert_eq!(h.opens(), 0);
    // Release: recovers within the backoff window.
    h.apply(Action::Busy(false));
    let more = run(&mut r, &h, 27_000);
    assert_eq!(r.state(), State::Running);
    assert!(!snapshots(&more).is_empty());
}

#[test]
fn busy_never_forces_the_claim() {
    let (mut r, h) = rig("0 busy=1\n0 plug\n");
    run(&mut r, &h, 10_000);
    assert!(
        h.calls()
            .iter()
            .all(|c| !matches!(c, Call::ControlOut { .. }))
    );
}

#[test]
fn untested_firmware_still_reads_confirmed_fields_only() {
    let (mut r, h) = rig("0 firmware=1770\n0 plug\n1000 mute=1,1\n");
    let lines = run(&mut r, &h, 2_000);
    let (_, last) = *snapshots(&lines).last().unwrap();
    assert_eq!(last.mics[0].mute, Field::Known(true));
    assert_eq!(
        last.mics[1].mute,
        Field::Unknown,
        "Guest mute is unconfirmed"
    );
    let Line::Snapshot { firmware, .. } = lines
        .iter()
        .find(|l| matches!(l, Line::Snapshot { .. }))
        .unwrap()
    else {
        unreachable!()
    };
    assert!(!firmware.is_tested());
}

#[test]
fn notifications_read_only_the_mapped_group() {
    // With a map for bit 1 -> Panel, a notification triggers an immediate read.
    static MAP: &[(u32, RegisterId)] = &[(2, RegisterId::Panel)];
    let t = SimTransport::from_scenario("0 plug\n").unwrap();
    let h = t.handle();
    let mut r = Reader::with_map(t, SimClock(h.clone()), MAP);
    run(&mut r, &h, 100);
    // Step until a poll has just run: the next step is an idle wait.
    loop {
        let before = h.calls().len();
        r.step(&mut |_| {});
        if h.calls()[before..]
            .iter()
            .any(|c| matches!(c, Call::ControlOut { .. }))
        {
            break;
        }
    }
    let before = h.calls().len();
    h.apply(Action::Notify(2));
    h.apply(Action::Gain(50, 40));
    r.step(&mut |_| {});
    let new: Vec<_> = h.calls()[before..].to_vec();
    let reads: Vec<u32> = new
        .iter()
        .filter_map(|c| match c {
            Call::ControlOut { command, .. } => *command,
            _ => None,
        })
        .collect();
    assert_eq!(
        reads,
        vec![0x0080_0000],
        "exactly one read for the mapped group"
    );
}

#[test]
fn no_forbidden_transfer_ever_reaches_the_transport() {
    let (mut r, h) = rig("0 plug\n1000 mute=1,0\n2000 unplug\n3000 plug\n");
    run(&mut r, &h, 6_000);
    for c in h.calls() {
        match c {
            Call::ControlOut {
                request_type,
                request,
                ..
            } => {
                assert_eq!((request_type, request), (0x21, 2));
            }
            Call::ControlIn {
                request_type,
                request,
                timeout_ms,
                ..
            } => {
                assert!(matches!((request_type, request), (0xA1, 3) | (0xA1, 0)));
                assert!(timeout_ms <= 1_000);
            }
            Call::Wait { timeout_ms } => assert!(timeout_ms <= 1_000),
            Call::Open | Call::Close => {}
        }
    }
}

#[test]
fn encoded_lines_match_the_shared_fixtures() {
    // The reader writes the exact bytes the core's fixtures hold.
    let dir = concat!(env!("CARGO_MANIFEST_DIR"), "/../../fixtures/reader-lines/");
    let read = |n: &str| std::fs::read_to_string(format!("{dir}{n}")).unwrap();
    assert_eq!(
        Line::Heartbeat { t: 2000 }.encode(),
        read("valid_heartbeat.json")
    );
    for (name, code) in [
        ("not_found", Fault::NotFound),
        ("busy", Fault::Busy),
        ("untested", Fault::Untested),
        ("invalid_reply", Fault::InvalidReply),
        ("transfer_error", Fault::TransferError),
        ("timeout", Fault::Timeout),
    ] {
        assert_eq!(
            Line::Fault { t: 300, code }.encode(),
            read(&format!("valid_fault_{name}.json"))
        );
    }
    let fw = vocaster_protocol::FirmwareId::parse(b"1769").unwrap();
    let unknown = Line::Snapshot {
        t: 20,
        firmware: fw.clone(),
        snapshot: vocaster_protocol::Snapshot::UNKNOWN,
    };
    assert_eq!(unknown.encode(), read("valid_snapshot_all_unknown.json"));
    // A full snapshot, built from simulated register bytes.
    let mut inputs = [0u8; 8];
    inputs[0] = 1;
    let mut panel = [0u8; 27];
    panel[3] = 58;
    panel[4] = 27;
    let bt = [0u8, 12];
    let snap = vocaster_protocol::Snapshot::parse(
        &fw,
        &vocaster_protocol::RegisterReads {
            inputs: Some(&inputs),
            panel: Some(&panel),
            bluetooth: Some(&bt),
        },
    );
    let line = Line::Snapshot {
        t: 1500,
        firmware: fw,
        snapshot: snap,
    };
    assert_eq!(line.encode(), read("valid_snapshot_tested.json"));
}

#[test]
fn a_stuck_session_start_is_retried_with_backoff_then_recovers() {
    // The device answers nothing until 20 s, as one left half-started does.
    let (mut r, h) = rig("0 stall=1\n0 plug\n20000 stall=0\n");
    let lines = run(&mut r, &h, 40_000);
    let f = faults(&lines);
    assert_eq!(f.len(), 1, "one timeout line, not one per retry: {f:?}");
    assert_eq!(f[0].1, Fault::Timeout);
    // 1 s, 2 s, 4 s, 8 s, then 10 s apart: far fewer than one a second.
    assert!(
        (6..=9).contains(&h.opens()),
        "attempts while stuck: {}",
        h.opens()
    );
    let s = snapshots(&lines);
    assert!(!s.is_empty(), "a snapshot once the device answers");
    assert!(
        s[0].0 >= 20_000 && s[0].0 <= 20_000 + 10_000 + 600,
        "first snapshot at {}",
        s[0].0
    );
    assert_eq!(r.state(), State::Running);
    assert_eq!(h.max_open(), 1, "every retry released the claim first");
    assert_eq!(h.opens(), h.closes() + 1);
    // A heartbeat or other line at least every 2 s throughout.
    let mut last = 0;
    for l in &lines {
        let t = match l {
            Line::Fault { t, .. } | Line::Heartbeat { t } | Line::Snapshot { t, .. } => *t,
        };
        assert!(t - last <= 2_000, "silent from {last} to {t}");
        last = t;
    }
}

#[test]
fn the_first_failed_session_starts_wait_one_two_then_four_seconds() {
    // Recovery after the third failure is seen at the fourth attempt.
    let (mut r, h) = rig("0 stall=1\n0 plug\n2000 stall=0\n");
    let lines = run(&mut r, &h, 12_000);
    assert_eq!(faults(&lines).len(), 1);
    let s = snapshots(&lines);
    // Attempts start near 0, 1.3, 3.5 s: the third succeeds.
    assert!(s[0].0 >= 3_000 && s[0].0 < 4_500, "{}", s[0].0);
}

#[test]
fn a_stop_request_ends_the_run_and_releases_the_claim() {
    use std::sync::Arc;
    use std::sync::atomic::{AtomicBool, Ordering};
    let (mut r, h) = rig("0 plug\n");
    let flag = Arc::new(AtomicBool::new(false));
    r.set_stop_flag(flag.clone());
    let _ = run(&mut r, &h, 500);
    assert!(h.is_open());
    flag.store(true, Ordering::Relaxed);
    let before = h.now_ms();
    r.step(&mut |_| panic!("no line after a stop request"));
    assert_eq!(h.now_ms(), before, "no further transfer after the request");
    assert!(r.stopped());
    r.shutdown();
    assert!(!h.is_open());
    assert_eq!(h.opens(), h.closes());
}
