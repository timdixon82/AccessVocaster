//! Stopping a real child process: graceful exit, a reader that ignores
//! SIGTERM, and no zombie left behind. Simulated programs only (/bin/sh).
#![cfg(all(unix, feature = "test-launcher"))]

use accessvocaster_core::ReaderLauncher;
use accessvocaster_core::TestLauncher;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

fn start(script: &str) -> (Box<dyn accessvocaster_core::ReaderProcess>, u32) {
    let mut launcher = TestLauncher::new("/bin/sh".into(), vec!["-c".into(), script.into()]);
    let process = launcher.launch().expect("launch");
    let pid = launcher.started.lock().expect("lock")[0];
    // Let the shell install its trap before we signal it.
    std::thread::sleep(Duration::from_millis(300));
    (process, pid)
}

/// True while the process table still holds the id (a zombie counts).
fn listed(pid: u32) -> bool {
    Command::new("/bin/kill")
        .args(["-0", &pid.to_string()])
        .stderr(Stdio::null())
        .status()
        .is_ok_and(|s| s.success())
}

#[test]
fn a_reader_that_exits_on_sigterm_is_not_killed_and_leaves_no_zombie() {
    let (mut process, pid) = start("trap 'exit 0' TERM; while :; do sleep 0.05; done");
    let t = Instant::now();
    process.kill();
    assert!(
        t.elapsed() < Duration::from_millis(1000),
        "took the grace period"
    );
    assert!(!listed(pid), "zombie or live process left");
}

#[test]
fn a_reader_that_ignores_sigterm_is_killed_after_the_grace_period() {
    let (mut process, pid) = start("trap '' TERM; while :; do sleep 0.05; done");
    let t = Instant::now();
    process.kill();
    let took = t.elapsed();
    assert!(
        took >= Duration::from_millis(1400),
        "killed too early: {took:?}"
    );
    assert!(
        took < Duration::from_millis(3000),
        "killed too late: {took:?}"
    );
    assert!(!listed(pid), "zombie or live process left");
}

#[test]
fn stopping_an_already_exited_reader_is_quick_and_clean() {
    let (mut process, pid) = start("exit 0");
    let t = Instant::now();
    process.kill();
    assert!(t.elapsed() < Duration::from_millis(500));
    assert!(!listed(pid));
}
