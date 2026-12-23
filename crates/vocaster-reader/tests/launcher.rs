//! The real launcher with real child processes: path rules, empty
//! environment, no PATH lookup, watchdog, restart and kill on drop. The
//! reader used is the test build with a simulated device. No USB.

#![cfg(unix)]

use accessvocaster_core::{
    BundleLauncher, Core, MAX_LINE_LEN, ManualClock, ProcessEvent, ReaderLauncher, ReaderProcess,
    ReaderSupervisor, Settings, TestLauncher, reader_path_for,
};
use std::fs;
use std::os::unix::fs::{PermissionsExt, symlink};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

const BIN: &str = env!("CARGO_BIN_EXE_accessvocaster-reader");
const FIVE_SECONDS: Duration = Duration::from_secs(5);

fn scenario(name: &str) -> String {
    format!(
        "{}/../../fixtures/reader-scenarios/{name}.scn",
        env!("CARGO_MANIFEST_DIR")
    )
}

/// A fresh fake bundle: `<root>/Test.app/Contents/{MacOS/App,Helpers/<reader>}`.
fn bundle(tag: &str) -> (PathBuf, PathBuf) {
    let root = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join(format!("launcher-{tag}"));
    let _ = fs::remove_dir_all(&root);
    let contents = root.join("Test.app/Contents");
    fs::create_dir_all(contents.join("MacOS")).unwrap();
    fs::create_dir_all(contents.join("Helpers")).unwrap();
    let exe = contents.join("MacOS/App");
    fs::write(&exe, b"app").unwrap();
    let helper = contents.join("Helpers/accessvocaster-reader");
    fs::copy(BIN, &helper).unwrap();
    (exe, helper)
}

#[test]
fn the_path_comes_from_the_executable_inside_the_bundle() {
    let (exe, helper) = bundle("ok");
    let got = reader_path_for(&exe).expect("a good bundle is accepted");
    assert!(got.is_absolute());
    assert_eq!(got, helper.canonicalize().unwrap());
}

#[test]
fn an_executable_outside_contents_macos_is_refused() {
    // A stray binary with a Helpers folder beside its parent, named wrongly.
    let (exe, _) = bundle("names");
    let contents = exe.parent().unwrap().parent().unwrap().to_path_buf();
    let renamed = contents.with_file_name("Stuff");
    fs::rename(&contents, &renamed).unwrap();
    assert!(
        reader_path_for(&renamed.join("MacOS/App")).is_err(),
        "folder not named Contents"
    );
    let (exe, _) = bundle("names2");
    let macos = exe.parent().unwrap().to_path_buf();
    let renamed = macos.with_file_name("bin");
    fs::rename(&macos, &renamed).unwrap();
    assert!(
        reader_path_for(&renamed.join("App")).is_err(),
        "folder not named MacOS"
    );
}

#[test]
fn a_missing_symlinked_or_non_executable_helper_is_refused() {
    let (exe, helper) = bundle("missing");
    fs::remove_file(&helper).unwrap();
    assert!(reader_path_for(&exe).is_err(), "missing file");

    // A symbolic link to a good reader outside the bundle.
    let (exe, helper) = bundle("link");
    let outside = helper.with_file_name("outside-copy");
    fs::rename(&helper, &outside).unwrap();
    let elsewhere = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join("outside-reader");
    fs::copy(&outside, &elsewhere).unwrap();
    fs::remove_file(&outside).unwrap();
    symlink(&elsewhere, &helper).unwrap();
    assert!(reader_path_for(&exe).is_err(), "symlink to a file outside");

    // The whole Helpers folder is a link to a folder outside.
    let (exe, helper) = bundle("dirlink");
    let folder = helper.parent().unwrap().to_path_buf();
    let moved = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join("outside-helpers");
    let _ = fs::remove_dir_all(&moved);
    fs::rename(&folder, &moved).unwrap();
    symlink(&moved, &folder).unwrap();
    assert!(reader_path_for(&exe).is_err(), "linked folder");

    let (exe, helper) = bundle("noexec");
    fs::set_permissions(&helper, fs::Permissions::from_mode(0o644)).unwrap();
    assert!(reader_path_for(&exe).is_err(), "not executable");

    // A directory in place of the file.
    let (exe, helper) = bundle("dir");
    fs::remove_file(&helper).unwrap();
    fs::create_dir(&helper).unwrap();
    assert!(reader_path_for(&exe).is_err(), "not a regular file");
}

#[test]
fn outside_a_bundle_the_real_launcher_refuses_to_start_anything() {
    // The test program is not inside an app bundle, so there is no helper.
    assert!(BundleLauncher::new().launch().is_err());
}

#[test]
fn the_test_launcher_refuses_a_relative_path_so_no_path_lookup_happens() {
    let mut l = TestLauncher::new(PathBuf::from("env"), vec![]);
    assert!(l.launch().is_err());
}

fn wait_for(mut p: Box<dyn ReaderProcess>) -> Vec<ProcessEvent> {
    let start = Instant::now();
    let mut got = Vec::new();
    while start.elapsed() < FIVE_SECONDS {
        match p.try_next() {
            Some(ProcessEvent::Exited) => {
                got.push(ProcessEvent::Exited);
                return got;
            }
            Some(e) => got.push(e),
            None => std::thread::sleep(Duration::from_millis(5)),
        }
    }
    panic!("the child did not exit in time: {got:?}");
}

/// Runs inside a copy of this test program that has a hostile environment.
#[test]
fn inner_environment_is_empty() {
    if std::env::var_os("AV_INNER").is_none() {
        return;
    }
    // The environment here holds hostile values (see the outer test). The
    // child prints its own environment and must print nothing.
    assert!(std::env::var_os("AV_HOSTILE").is_some());
    let mut l = TestLauncher::new(PathBuf::from("/usr/bin/env"), vec![]);
    let events = wait_for(l.launch().expect("env starts"));
    assert_eq!(
        events,
        vec![ProcessEvent::Exited],
        "the child saw variables"
    );
}

#[test]
fn the_child_gets_an_empty_environment_and_no_path() {
    let exe = std::env::current_exe().unwrap();
    let status = Command::new(exe)
        .args(["--exact", "inner_environment_is_empty", "--nocapture"])
        .env("AV_INNER", "1")
        .env("AV_HOSTILE", "1")
        .env("AV_READER_PATH", "/tmp/evil")
        .env("PATH", "/nonexistent/evil")
        .status()
        .unwrap();
    assert!(status.success());
}

#[test]
fn stderr_is_accepted_only_as_a_fixed_fault_code_and_lines_are_bounded() {
    let sh = |script: &str| TestLauncher::new("/bin/sh".into(), vec!["-c".into(), script.into()]);
    let events = wait_for(sh("echo 'fault: busy' >&2").launch().unwrap());
    assert_eq!(
        events,
        vec![ProcessEvent::Exited],
        "a fixed code is accepted quietly"
    );

    let events = wait_for(sh("echo 'my secret path /Users/x' >&2").launch().unwrap());
    assert_eq!(
        events,
        vec![ProcessEvent::Line(b"stderr".to_vec()), ProcessEvent::Exited],
        "other text is dropped and counted as one bad line"
    );

    let events = wait_for(
        sh("head -c 20000 /dev/zero | tr '\\0' a; echo")
            .launch()
            .unwrap(),
    );
    match &events[0] {
        ProcessEvent::Line(l) => assert_eq!(l.len(), MAX_LINE_LEN + 1, "cut so the parser refuses"),
        other => panic!("{other:?}"),
    }
}

struct Rig {
    clock: ManualClock,
    core: Core,
    sup: ReaderSupervisor,
    started: std::sync::Arc<std::sync::Mutex<Vec<u32>>>,
}

impl Rig {
    fn new(path: &str, args: &[&str]) -> Self {
        let launcher = TestLauncher::new(path.into(), args.iter().map(|s| (*s).into()).collect());
        let started = launcher.started.clone();
        let clock = ManualClock::new();
        let core = Core::new(Box::new(clock.clone()), Settings::default());
        let mut sup = ReaderSupervisor::new(Box::new(launcher), Box::new(clock.clone()));
        sup.start();
        Self {
            clock,
            core,
            sup,
            started,
        }
    }

    fn pids(&self) -> Vec<u32> {
        self.started.lock().unwrap().clone()
    }

    /// Poll until the core queues an announcement with this text.
    fn until_announced(&mut self, text: &str) {
        let start = Instant::now();
        while start.elapsed() < FIVE_SECONDS {
            self.sup.poll(&mut self.core);
            self.core.tick();
            while let Some(a) = self.core.next_announcement() {
                let done = a.id;
                if a.text == text {
                    return;
                }
                self.core.announcement_done(done);
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        panic!("never announced {text:?}");
    }
}

fn alive(pid: u32) -> bool {
    Command::new("ps")
        .args(["-p", &pid.to_string()])
        .stdout(Stdio::null())
        .status()
        .unwrap()
        .success()
}

#[test]
fn a_silent_reader_is_killed_and_replaced_after_three_seconds() {
    let mut rig = Rig::new("/bin/sleep", &["60"]);
    rig.sup.poll(&mut rig.core);
    let first = rig.pids();
    assert_eq!(first.len(), 1);
    assert!(alive(first[0]));
    rig.clock.advance(3_000);
    rig.until_announced("Reader restarted.");
    assert!(!alive(first[0]), "the old reader is dead and reaped");
    rig.clock.advance(1_000);
    rig.sup.poll(&mut rig.core);
    assert_eq!(
        rig.pids().len(),
        2,
        "a new reader started after the backoff"
    );
}

#[test]
fn a_reader_that_writes_garbage_is_restarted() {
    let mut rig = Rig::new("/usr/bin/yes", &[]);
    rig.until_announced("Reader restarted.");
    assert!(!alive(rig.pids()[0]));
}

#[test]
fn a_reader_that_exits_is_restarted_and_the_sim_reader_gives_real_state() {
    let scn = scenario("connect");
    let mut rig = Rig::new(BIN, &["--scenario", &scn]);
    let start = Instant::now();
    let mut connected = false;
    while !connected && start.elapsed() < FIVE_SECONDS {
        rig.sup.poll(&mut rig.core);
        connected = rig.core.status_text().starts_with("Vocaster connected.");
        std::thread::sleep(Duration::from_millis(5));
    }
    assert!(connected, "{}", rig.core.status_text());
    // The scenario ends and the reader exits: restart.
    rig.until_announced("Reader restarted.");
}

#[test]
fn dropping_the_supervisor_kills_the_reader() {
    let rig = Rig::new("/bin/sleep", &["60"]);
    let Rig {
        mut sup,
        mut core,
        started,
        ..
    } = rig;
    sup.poll(&mut core);
    let pid = started.lock().unwrap()[0];
    assert!(alive(pid));
    drop(sup);
    assert!(!alive(pid), "no reader is left running");
}

#[test]
fn a_reader_whose_output_pipe_is_closed_exits_by_itself() {
    // The app was killed: nothing reads the pipe. The reader's write fails
    // and it stops (a closed pipe is the parent going away).
    // The scenario must write far more than a pipe holds (64 KiB on Linux),
    // or a fast reader can finish into the buffer before the pipe closes and
    // exit 0. With this much output it is blocked or failing on the closed pipe.
    let mut text = String::from("500 plug\n");
    for i in 0..20_000 {
        text.push_str(&format!("{} mute=1,{}\n", 1000 + i, i % 2));
    }
    text.push_str("30000 end\n");
    let scn = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join("closed-pipe.scn");
    fs::write(&scn, text).unwrap();
    let mut child = Command::new(BIN)
        .arg("--scenario")
        .arg(&scn)
        .env_clear()
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    drop(child.stdout.take());
    let start = Instant::now();
    loop {
        if let Some(status) = child.try_wait().unwrap() {
            assert_eq!(status.code(), Some(1), "stopped because the write failed");
            return;
        }
        assert!(start.elapsed() < FIVE_SECONDS, "the reader kept running");
        std::thread::sleep(Duration::from_millis(5));
    }
}
