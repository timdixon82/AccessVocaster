//! Acceptance tests for the policy, reminders, notices and safety rules.
//! Simulated state only: no audio, no USB, virtual clock.

mod common;
use accessvocaster_core::{FaultCode, OutputState, Priority, Settings, ToneId};
use common::*;
use vocaster_protocol::Snapshot;

fn connected(r: &mut Rig) {
    r.send(snap([false, false], [20, 20]));
    r.drain();
}

#[test]
fn ten_mute_toggles_in_ten_seconds_give_one_final_announcement() {
    let mut r = Rig::new();
    connected(&mut r);
    for i in 1..=10u64 {
        r.at(i * 1_000);
        r.send(snap([i % 2 == 1, false], [20, 20]));
    }
    // Ten toggles end on the original state (live). Nothing was pulled in
    // between, so the front end sees one announcement: the final state.
    let a = r.drain();
    assert_eq!(a.len(), 1);
    assert_eq!(a[0].tone, ToneId::Unmuted);
    assert_eq!(a[0].text, "Host live.");
    assert!(r.drain().is_empty());
}

#[test]
fn mute_during_gain_playback_plays_at_once() {
    let mut r = Rig::new();
    connected(&mut r);
    r.clock.set(100);
    r.send(snap([false, false], [30, 20]));
    r.at(300);
    let gain = r.core.next_announcement().expect("gain");
    assert_eq!(gain.priority, Priority::Normal);
    // Gain is still playing (not done). A mute arrives.
    r.clock.set(320);
    r.send(snap([true, false], [30, 20]));
    let mute = r.core.next_announcement().expect("mute interrupts gain");
    assert_eq!(mute.tone, ToneId::Muted);
    // A second mute waits for the first mute instead of interrupting it.
    r.clock.set(340);
    r.send(snap([true, true], [30, 20]));
    assert!(r.core.next_announcement().is_none());
    r.core.announcement_done(mute.id);
    assert_eq!(
        r.core.next_announcement().expect("guest mute").text,
        "Guest muted."
    );
}

#[test]
fn gain_settles_180_ms_and_newer_replaces_older_even_when_queued() {
    let mut r = Rig::new();
    connected(&mut r);
    r.clock.set(1_000);
    r.send(snap([false, false], [21, 20]));
    r.silent_at(1_179);
    assert!(r.drain().is_empty());
    r.silent_at(1_180);
    // Queued but not yet taken; a newer value replaces it.
    r.clock.set(1_300);
    r.send(snap([false, false], [25, 20]));
    r.silent_at(1_480);
    assert_eq!(r.texts(), ["Host gain 25 decibels."]);
}

#[test]
fn reminder_is_per_microphone_and_stops_on_unmute() {
    let mut r = Rig::with_settings(reminder_settings(true, true, 10));
    r.send(snap([true, false], [20, 20]));
    r.drain();
    r.at(10_000);
    let a = r.drain();
    assert_eq!(a.len(), 1);
    assert_eq!(a[0].tone, ToneId::Reminder);
    r.send(snap([true, true], [20, 20]));
    r.drain();
    r.at(20_000);
    assert_eq!(
        r.drain().len(),
        2,
        "Host and Guest (muted at 10 s) due at 20 s"
    );
    r.send(snap([true, false], [20, 20]));
    r.drain();
    r.at(30_000);
    let tones: Vec<_> = r.drain().iter().map(|a| a.tone).collect();
    assert_eq!(tones, [ToneId::Reminder], "only Host still muted");
    r.send(snap([false, false], [20, 20]));
    r.drain();
    r.at(60_000);
    assert!(r.drain().is_empty());
}

#[test]
fn reminder_is_off_by_default() {
    let mut r = Rig::new();
    r.send(snap([true, true], [20, 20]));
    r.drain();
    r.at(600_000);
    assert!(r.drain().is_empty());
}

#[test]
fn reminder_stops_on_disconnect_unknown_output_loss_and_sleep() {
    for stop in ["disconnect", "unknown", "output", "sleep", "silent_reader"] {
        let mut r = Rig::with_settings(reminder_settings(true, false, 10));
        r.send(snap([true, false], [20, 20]));
        r.drain();
        r.at(5_000);
        match stop {
            "disconnect" => r.fault(FaultCode::NotFound),
            "unknown" => r.fault(FaultCode::InvalidReply),
            "output" => r.core.on_output_state(OutputState::Lost),
            "sleep" => r.core.on_sleep(),
            _ => {}
        }
        if stop == "silent_reader" {
            r.silent_at(20_000);
        } else {
            r.at(60_000);
        }
        let tones: Vec<_> = r.drain().iter().map(|a| a.tone).collect();
        assert!(!tones.contains(&ToneId::Reminder), "{stop}: {tones:?}");
    }
}

#[test]
fn reminder_is_suspended_while_something_plays() {
    let mut r = Rig::with_settings(reminder_settings(true, false, 10));
    r.send(snap([true, false], [20, 20]));
    let _connected_playing = r.core.next_announcement().expect("connected");
    r.at(10_000);
    assert!(
        r.core.next_announcement().is_none(),
        "suspended while playing"
    );
    r.core.announcement_done(1);
    r.at(20_000);
    assert_eq!(r.drain()[0].tone, ToneId::Reminder);
}

#[test]
fn disconnect_then_unknown_never_announces_unmuted() {
    let mut r = Rig::new();
    r.send(snap([true, true], [20, 20]));
    r.drain();
    r.at(1_000);
    r.fault(FaultCode::NotFound);
    r.send(Snapshot::UNKNOWN);
    r.fault(FaultCode::Timeout);
    r.at(2_000);
    let all = r.drain();
    for a in &all {
        assert_ne!(a.tone, ToneId::Unmuted, "{a:?}");
        assert!(!a.text.contains("live"), "{a:?}");
    }
    let status = r.core.status_text();
    assert!(!status.contains("live"), "{status}");
    assert!(status.contains("state unknown"), "{status}");
}

#[test]
fn unknown_mute_while_connected_says_state_unknown() {
    let mut r = Rig::new();
    connected(&mut r);
    r.at(1_000);
    r.fault(FaultCode::InvalidReply);
    let t = r.texts();
    assert_eq!(t, ["Host state unknown.", "Guest state unknown."]);
}

#[test]
fn untested_notice_once_per_firmware_and_again_for_a_different_one() {
    let mut r = Rig::new();
    r.send_fw("1770", snap([false, false], [20, 20]));
    let a = r.drain();
    let notices: Vec<_> = a.iter().filter(|a| a.untested_notice).collect();
    assert_eq!(notices.len(), 1);
    assert!(notices[0].text.contains("1770"));
    assert!(r.core.status_text().contains("Untested firmware 1770"));

    r.at(1_000);
    r.send_fw("1770", snap([true, false], [20, 20]));
    assert!(r.drain().iter().all(|a| !a.untested_notice));

    r.send_fw("1771", snap([true, false], [20, 20]));
    let second: Vec<_> = r
        .drain()
        .into_iter()
        .filter(|a| a.untested_notice)
        .collect();
    assert_eq!(second.len(), 1);
    assert!(second[0].text.contains("1771"));

    // A tested firmware gives no notice and no status line.
    r.send_fw("1769", snap([true, false], [20, 20]));
    assert!(r.drain().iter().all(|a| !a.untested_notice));
    assert!(!r.core.status_text().contains("Untested"));
}

#[test]
fn output_loss_flushes_and_resume_announces_once() {
    let mut r = Rig::new();
    connected(&mut r);
    r.clock.set(500);
    r.send(snap([true, false], [20, 20]));
    r.core.on_output_state(OutputState::Lost);
    assert!(r.drain().is_empty(), "queue flushed");
    r.clock.set(900);
    r.send(snap([false, false], [20, 20]));
    assert!(r.drain().is_empty(), "nothing announced while lost");
    assert!(r.core.status_text().contains("Output lost"));
    r.core.on_output_state(OutputState::Available);
    r.core.on_output_state(OutputState::Available);
    assert_eq!(r.texts(), ["Announcements resumed."]);
    assert!(!r.core.status_text().contains("Output lost"));
}

#[test]
fn sleep_and_wake_speak_only_changes() {
    let mut r = Rig::new();
    connected(&mut r);
    r.core.on_sleep();
    r.silent_at(60_000);
    r.core.on_wake();
    r.send(snap([false, false], [20, 20]));
    assert!(r.drain().is_empty(), "nothing changed while asleep");
    r.clock.set(61_000);
    r.send(snap([true, false], [20, 20]));
    assert_eq!(r.texts(), ["Host muted."]);
}

#[test]
fn silent_reader_goes_unknown_then_restart_is_announced_once() {
    let mut r = Rig::new();
    r.send(snap([true, false], [20, 20]));
    r.drain();
    r.silent_at(3_001);
    assert_eq!(r.texts(), ["Host state unknown.", "Guest state unknown."]);
    r.silent_at(4_000);
    assert!(r.drain().is_empty(), "not repeated");
    r.send(snap([true, false], [20, 20]));
    let t = r.texts();
    assert!(t.contains(&"Reader restarted.".to_owned()), "{t:?}");
    assert!(t.contains(&"Host muted.".to_owned()), "{t:?}");
    assert_eq!(t.iter().filter(|x| x.contains("restarted")).count(), 1);
}

#[test]
fn busy_fault_is_announced_once() {
    let mut r = Rig::new();
    r.fault(FaultCode::Busy);
    r.fault(FaultCode::Busy);
    assert_eq!(
        r.texts(),
        ["Vocaster Hub is using the device. Trying again."]
    );
    assert!(r.core.status_text().contains("Close Hub"));
}

#[test]
fn settings_json_round_trip_and_rejection() {
    let mut r = Rig::new();
    assert!(
        r.core
            .apply_settings_json("{\"reminder_host\":true,\"reminder_seconds\":10}")
            .is_ok()
    );
    let saved = r.core.settings_json();
    assert!(saved.contains("\"reminder_host\":true"));
    assert!(saved.contains("\"reminder_seconds\":10"));
    assert!(
        r.core
            .apply_settings_json("{\"reminder_seconds\":1}")
            .is_err()
    );
    assert_eq!(r.core.settings_json(), saved, "bad text changes nothing");
    let _ = Settings::default();
}

#[test]
fn status_text_matches_design_wording() {
    let mut r = Rig::new();
    assert_eq!(
        r.core.status_text(),
        "Vocaster not connected. Microphone state unknown."
    );
    r.send(snap([true, false], [24, 18]));
    assert_eq!(
        r.core.status_text(),
        "Vocaster connected. Host muted, gain 24 decibels. Guest live, gain 18 decibels. Host selected."
    );
}

#[test]
fn untested_notice_stays_pending_until_it_is_spoken() {
    // Asleep at first sight: nothing is queued and nothing is marked seen.
    let mut r = Rig::new();
    r.core.on_sleep();
    r.send_fw("1770", snap([false, false], [20, 20]));
    assert!(r.drain().is_empty());
    r.core.on_wake();
    r.clock.set(1_000);
    r.core.tick();
    let first = r.drain();
    assert_eq!(first.iter().filter(|a| a.untested_notice).count(), 1);
    // Spoken and reported done: not repeated.
    r.send_fw("1770", snap([true, false], [20, 20]));
    r.clock.set(2_000);
    r.core.tick();
    assert!(r.drain().iter().all(|a| !a.untested_notice));
}

#[test]
fn untested_notice_lost_before_it_is_spoken_is_queued_again() {
    // Queued, then output is lost before the front end speaks it.
    let mut r = Rig::new();
    r.send_fw("1770", snap([false, false], [20, 20]));
    let queued = take_notice(&mut r);
    assert!(queued.untested_notice);
    r.core.on_output_state(OutputState::Lost);
    r.core.on_output_state(OutputState::Available);
    r.clock.set(1_000);
    r.core.tick();
    let again = r.drain();
    assert_eq!(again.iter().filter(|a| a.untested_notice).count(), 1);
}

#[test]
fn a_notice_is_not_seen_while_it_is_still_playing() {
    let mut r = Rig::new();
    r.send_fw("1770", snap([false, false], [20, 20]));
    let playing = take_notice(&mut r);
    assert!(playing.untested_notice);
    // Not reported done yet: a new snapshot must not queue a second copy.
    r.send_fw("1770", snap([true, false], [20, 20]));
    r.core.announcement_done(playing.id);
    assert!(r.drain().iter().all(|a| !a.untested_notice));
}

#[test]
fn a_mute_change_interrupts_the_notice_and_the_notice_is_not_marked_seen() {
    let mut r = Rig::new();
    r.send_fw("1770", snap([false, false], [20, 20]));
    let notice = take_notice(&mut r);
    r.at(500);
    r.send_fw("1770", snap([true, false], [20, 20]));
    let next = r.core.next_announcement().expect("mute interrupts");
    assert!(!next.untested_notice && next.text.contains("Host muted"));
    r.core.announcement_done(next.id);
    // The front end abandoned the notice when the mute began. A late done
    // for it must not record it as spoken.
    assert!(!r.core.announcement_done(notice.id));
    r.at(2_000);
    assert_eq!(r.drain().iter().filter(|a| a.untested_notice).count(), 1);
}

#[test]
fn the_queue_does_not_stall_behind_a_notice_that_is_never_reported_done() {
    let mut r = Rig::new();
    r.send_fw("1770", snap([false, false], [20, 20]));
    let _notice = take_notice(&mut r);
    let mut guest = snap([false, false], [20, 20]);
    guest.selection = vetoed_selection();
    r.send_fw("1770", guest);
    assert!(
        r.core.next_announcement().is_none(),
        "waits while the notice plays"
    );
    r.at(20_000);
    assert!(
        r.core.next_announcement().is_none(),
        "still inside the limit"
    );
    r.at(31_000);
    let next = r.core.next_announcement().expect("the queue moves on");
    assert!(next.text.contains("Guest selected") || next.untested_notice);
    // The notice was never heard, so it is queued again, not lost.
    r.core.announcement_done(next.id);
    let rest = r.drain();
    let notices =
        rest.iter().filter(|a| a.untested_notice).count() + usize::from(next.untested_notice);
    assert_eq!(notices, 1);
}

#[test]
fn choosing_an_output_is_silent_and_a_returning_output_announces_once() {
    let mut r = Rig::new();
    connected(&mut r);
    // The app starts with no output chosen.
    r.core.on_output_state(OutputState::Lost);
    r.drain();
    r.clock.set(500);
    r.send(snap([true, false], [20, 20]));
    r.core.on_output_state(OutputState::Chosen);
    assert!(
        r.drain().is_empty(),
        "choosing speaks nothing, not even resumed"
    );
    assert!(!r.core.status_text().contains("Output lost"));
    // Changing the output while it is lost is also a choice.
    r.core.on_output_state(OutputState::Lost);
    r.core.on_output_state(OutputState::Chosen);
    assert!(r.drain().is_empty());
    // A device that goes and returns is resumed.
    r.core.on_output_state(OutputState::Lost);
    r.core.on_output_state(OutputState::Available);
    assert_eq!(r.texts(), ["Announcements resumed."]);
}

#[test]
fn hub_conflict_is_spoken_once_then_at_most_every_five_minutes() {
    let mut r = Rig::new();
    r.fault(FaultCode::Busy);
    assert_eq!(r.drain().len(), 1);
    r.at(1_000);
    r.fault(FaultCode::NotFound);
    r.fault(FaultCode::Busy);
    assert!(r.drain().is_empty(), "inside five minutes");
    r.at(301_000);
    r.fault(FaultCode::NotFound);
    r.fault(FaultCode::Busy);
    assert_eq!(r.drain().len(), 1);
}

#[test]
fn reader_restart_is_announced_once() {
    let mut r = Rig::new();
    connected(&mut r);
    r.core.on_reader_restarted();
    assert_eq!(
        r.drain().len(),
        3,
        "two unknown states and reader restarted"
    );
    r.at(2_000);
    r.send(snap([false, false], [20, 20]));
    r.drain();
    r.at(10_000);
    assert!(r.drain().iter().all(|a| !a.text.contains("restarted")));
}

fn vetoed_selection() -> vocaster_protocol::Field<vocaster_protocol::Mic> {
    vocaster_protocol::Field::Known(vocaster_protocol::Mic::Guest)
}

/// Finish other announcements and hold the notice as "playing".
fn take_notice(r: &mut Rig) -> accessvocaster_core::Announcement {
    while let Some(a) = r.core.next_announcement() {
        if a.untested_notice {
            return a;
        }
        r.core.announcement_done(a.id);
    }
    panic!("no notice was queued");
}

#[test]
fn per_event_toggles_silence_only_their_event() {
    let mut r = Rig::with_settings(Settings {
        announce_mute: false,
        announce_selection: false,
        announce_connection: false,
        announce_gain_guest: false,
        ..Settings::default()
    });
    r.send(snap([false, false], [20, 20]));
    assert!(r.drain().is_empty(), "connection is off");
    r.clock.set(1_000);
    r.send(snap([true, false], [30, 30]));
    r.at(1_300);
    let texts = r.texts();
    assert_eq!(
        texts,
        ["Host gain 30 decibels."],
        "mute and Guest gain are off"
    );
}

#[test]
fn reminder_events_toggle_stops_the_reminder_tone() {
    let mut r = Rig::with_settings(Settings {
        announce_reminder: false,
        ..reminder_settings(true, false, 5)
    });
    r.send(snap([true, false], [20, 20]));
    r.drain();
    r.at(20_000);
    assert!(
        r.drain().iter().all(|a| a.tone != ToneId::Reminder),
        "no reminder tone when reminder events are off"
    );
}

#[test]
fn test_announcement_text_is_the_design_wording() {
    let mut r = Rig::new();
    r.core.request_test_announcement();
    assert_eq!(r.texts(), ["This is a test announcement."]);
}
