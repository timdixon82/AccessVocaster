//! Latency harness for the software stages (architecture section 7, layer 6).
//!
//! A scripted change goes through the real core: reader message in, policy,
//! queue, announcement out. The time is measured with a real clock around
//! those calls only. No audio, no device. The limit is 20 ms at the 99th
//! percentile. Runner timings are noisy: loosen the limit only with Jacob's
//! agreement (step 4 brief section 4.1, item 9).

mod common;

use common::{Rig, snap};
use std::time::{Duration, Instant};

const RUNS: usize = 2_000;
const LIMIT: Duration = Duration::from_millis(20);

fn percentile(sorted: &[Duration], p: usize) -> Duration {
    sorted[(sorted.len() * p / 100).min(sorted.len() - 1)]
}

#[test]
fn a_mute_change_reaches_the_front_end_within_the_software_limit() {
    let mut r = Rig::new();
    r.send(snap([false, false], [20, 20]));
    r.drain();
    let mut samples = Vec::with_capacity(RUNS);
    for i in 0..RUNS {
        let muted = i % 2 == 0;
        let frame = snap([muted, false], [20, 20]);
        let t = (i as u64 + 1) * 1_000;
        r.clock.set(t);
        let started = Instant::now();
        r.send(frame);
        r.core.tick();
        let a = r.core.next_announcement().expect("a mute change announces");
        samples.push(started.elapsed());
        r.core.announcement_done(a.id);
    }
    samples.sort();
    let p99 = percentile(&samples, 99);
    println!(
        "software stages: median {:?}, p99 {:?}",
        percentile(&samples, 50),
        p99
    );
    assert!(p99 < LIMIT, "p99 {p99:?} is over {LIMIT:?}");
}

#[test]
fn the_harness_itself_fails_when_the_limit_is_exceeded() {
    let slow = vec![Duration::from_millis(25); 100];
    assert!(percentile(&slow, 99) >= LIMIT);
}
