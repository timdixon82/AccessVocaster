//! Supervisor tests with a fake launcher and a virtual clock. No process, no USB.

use accessvocaster_core::{
    Announcement, Core, LaunchError, ManualClock, ProcessEvent, ReaderLauncher, ReaderProcess,
    ReaderSupervisor, Settings,
};
use std::cell::RefCell;
use std::collections::VecDeque;
use std::rc::Rc;

#[derive(Default)]
struct World {
    launches: usize,
    kills: usize,
    fail_launch: bool,
    queues: Vec<VecDeque<ProcessEvent>>,
}

struct FakeLauncher(Rc<RefCell<World>>);
struct FakeProcess(Rc<RefCell<World>>, usize);

impl ReaderLauncher for FakeLauncher {
    fn launch(&mut self) -> Result<Box<dyn ReaderProcess>, LaunchError> {
        let mut w = self.0.borrow_mut();
        if w.fail_launch {
            return Err(LaunchError);
        }
        w.launches += 1;
        w.queues.push(VecDeque::new());
        let id = w.queues.len() - 1;
        Ok(Box::new(FakeProcess(self.0.clone(), id)))
    }
}

impl ReaderProcess for FakeProcess {
    fn try_next(&mut self) -> Option<ProcessEvent> {
        self.0.borrow_mut().queues[self.1].pop_front()
    }
    fn kill(&mut self) {
        self.0.borrow_mut().kills += 1;
    }
}

struct Rig {
    world: Rc<RefCell<World>>,
    clock: ManualClock,
    core: Core,
    sup: ReaderSupervisor,
}

const HEARTBEAT: &[u8] = br#"{"v":1,"t":5,"kind":"heartbeat"}"#;
const SNAPSHOT: &str = r#"{"v":1,"t":5,"kind":"snapshot","firmware":"1769","fields":{"mute_host":true,"mute_guest":false,"gain_host":40,"gain_guest":40,"enhance_host":false,"enhance_guest":false,"auto_active_host":false,"auto_active_guest":false,"auto_result_host":false,"auto_result_guest":false,"phantom_host":false,"phantom_guest":false,"selection":"host","bt_power":false,"bt_volume":0}}"#;

impl Rig {
    fn new() -> Self {
        let world = Rc::new(RefCell::new(World::default()));
        let clock = ManualClock::new();
        let core = Core::new(Box::new(clock.clone()), Settings::default());
        let mut sup = ReaderSupervisor::new(
            Box::new(FakeLauncher(world.clone())),
            Box::new(clock.clone()),
        );
        sup.start();
        Self {
            world,
            clock,
            core,
            sup,
        }
    }

    /// Advance to `ms` in 50 ms steps, polling the supervisor and core.
    fn run_to(&mut self, ms: u64) {
        let mut t = accessvocaster_core::Clock::now_ms(&self.clock);
        while t < ms {
            t = (t + 50).min(ms);
            self.clock.set(t);
            self.sup.poll(&mut self.core);
            self.core.tick();
        }
    }

    fn feed(&self, process: usize, line: &[u8]) {
        self.world.borrow_mut().queues[process].push_back(ProcessEvent::Line(line.to_vec()));
    }

    fn launches(&self) -> usize {
        self.world.borrow().launches
    }

    fn drain(&mut self) -> Vec<Announcement> {
        let mut out = Vec::new();
        while let Some(a) = self.core.next_announcement() {
            self.core.announcement_done(a.id);
            out.push(a);
        }
        out
    }

    fn restarted_count(&mut self) -> usize {
        self.drain()
            .iter()
            .filter(|a| a.text.contains("restarted"))
            .count()
    }
}

#[test]
fn a_healthy_reader_is_left_alone() {
    let mut r = Rig::new();
    r.run_to(50);
    assert_eq!(r.launches(), 1);
    for s in 1..=10u64 {
        r.feed(0, HEARTBEAT);
        r.run_to(s * 1_000);
    }
    assert_eq!(r.launches(), 1);
    assert_eq!(r.world.borrow().kills, 0);
}

#[test]
fn heartbeat_loss_kills_and_restarts_with_one_announcement() {
    let mut r = Rig::new();
    r.run_to(50);
    r.feed(0, SNAPSHOT.as_bytes());
    r.run_to(1_000);
    r.drain();
    r.run_to(3_200);
    assert_eq!(r.world.borrow().kills, 1);
    r.run_to(3_400);
    assert_eq!(r.launches(), 2);
    assert_eq!(r.restarted_count(), 1);
    // The new reader speaks: no second announcement.
    r.feed(1, SNAPSHOT.as_bytes());
    r.run_to(5_000);
    assert_eq!(r.restarted_count(), 0);
}

#[test]
fn process_exit_restarts_and_announces_once() {
    let mut r = Rig::new();
    r.run_to(50);
    r.feed(0, HEARTBEAT);
    r.run_to(500);
    r.world.borrow_mut().queues[0].push_back(ProcessEvent::Exited);
    r.run_to(700);
    assert_eq!(r.launches(), 2);
    assert_eq!(r.restarted_count(), 1);
}

#[test]
fn a_reader_that_dies_at_once_backs_off() {
    let mut r = Rig::new();
    let mut at = 0;
    // Each launched reader exits without one valid line.
    for _ in 0..6 {
        r.run_to(at + 50);
        let id = r.world.borrow().queues.len().saturating_sub(1);
        r.world.borrow_mut().queues[id].push_back(ProcessEvent::Exited);
        at += 50;
    }
    // Backoff: 0 s, 1 s, 2 s, 5 s ... so six quick polls cannot spawn six readers.
    assert!(r.launches() <= 3, "launches: {}", r.launches());
    r.run_to(20_000);
    let l = r.launches();
    assert!((4..=6).contains(&l), "launches after 20 s: {l}");
    assert_eq!(
        r.restarted_count(),
        1,
        "announced once while it keeps dying"
    );
}

#[test]
fn three_malformed_lines_in_a_row_restart_but_two_do_not() {
    let mut r = Rig::new();
    r.run_to(50);
    r.feed(0, b"garbage");
    r.feed(0, b"{\"v\":2}");
    r.feed(0, HEARTBEAT);
    r.feed(0, b"garbage");
    r.feed(0, b"garbage");
    r.run_to(100);
    assert_eq!(r.world.borrow().kills, 0, "a valid line resets the count");
    r.feed(0, b"garbage");
    r.run_to(150);
    assert_eq!(r.world.borrow().kills, 1);
    r.run_to(300);
    assert_eq!(r.launches(), 2);
}

#[test]
fn a_line_that_carries_tested_is_malformed() {
    let mut r = Rig::new();
    r.run_to(50);
    let with_tested = SNAPSHOT.replace(
        "\"firmware\":\"1769\",",
        "\"firmware\":\"1769\",\"tested\":true,",
    );
    for _ in 0..3 {
        r.feed(0, with_tested.as_bytes());
    }
    r.run_to(100);
    assert_eq!(r.world.borrow().kills, 1);
}

#[test]
fn sleep_stops_the_reader_and_wake_starts_one_silently() {
    let mut r = Rig::new();
    r.run_to(50);
    r.feed(0, SNAPSHOT.as_bytes());
    r.run_to(1_000);
    r.drain();
    r.sup.on_sleep(&mut r.core);
    assert!(!r.sup.is_running());
    assert_eq!(r.world.borrow().kills, 1);
    // Long sleep: the watchdog must not fire.
    r.run_to(60_000);
    assert_eq!(r.launches(), 1);
    r.sup.on_wake(&mut r.core);
    r.run_to(60_100);
    assert_eq!(r.launches(), 2);
    // Same state after wake: nothing is spoken.
    r.feed(1, SNAPSHOT.as_bytes());
    r.run_to(62_000);
    r.feed(1, HEARTBEAT);
    r.run_to(63_000);
    assert!(r.drain().is_empty());
}

#[test]
fn wake_speaks_only_if_the_state_changed() {
    let mut r = Rig::new();
    r.run_to(50);
    r.feed(0, SNAPSHOT.as_bytes());
    r.run_to(1_000);
    r.drain();
    r.sup.on_sleep(&mut r.core);
    r.run_to(10_000);
    r.sup.on_wake(&mut r.core);
    r.run_to(10_100);
    r.feed(
        1,
        SNAPSHOT
            .replace("\"mute_host\":true", "\"mute_host\":false")
            .as_bytes(),
    );
    r.run_to(10_300);
    let spoken = r.drain();
    assert_eq!(spoken.len(), 1);
    assert!(spoken[0].text.contains("Host"));
}

#[test]
fn a_launch_failure_retries_with_backoff() {
    let mut r = Rig::new();
    r.world.borrow_mut().fail_launch = true;
    r.run_to(1_500);
    assert_eq!(r.launches(), 0);
    r.world.borrow_mut().fail_launch = false;
    r.run_to(8_000);
    assert_eq!(r.launches(), 1);
}
