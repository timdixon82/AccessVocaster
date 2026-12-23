//! On-request announcements, "silence for now", the status view and the
//! persisted untested-firmware notice. Simulated state only.

mod common;
use accessvocaster_core::{Core, Link, ManualClock, MuteView, ReaderMessage, Settings};
use common::*;
use vocaster_protocol::{FirmwareId, Snapshot};

fn untested(id: &str) -> ReaderMessage {
    ReaderMessage::Snapshot {
        firmware: FirmwareId::parse(id.as_bytes()).unwrap(),
        snapshot: Snapshot::UNKNOWN,
    }
}

#[test]
fn status_speech_ignores_the_speech_setting_and_names_the_state() {
    let mut r = Rig::with_settings(Settings {
        speech: false,
        ..Settings::default()
    });
    r.core.request_status_speech();
    let a = r.core.next_announcement().expect("asked for, so spoken");
    assert!(a.text.starts_with("Vocaster not connected"), "{}", a.text);
}

#[test]
fn silence_for_now_stops_announcements_and_resumes() {
    let mut r = Rig::new();
    r.core.set_silenced(true);
    assert!(r.core.status_view().silenced);
    r.core.request_test_announcement();
    assert!(r.core.next_announcement().is_none());
    r.core.set_silenced(false);
    r.core.request_test_announcement();
    assert!(r.core.next_announcement().is_some());
}

#[test]
fn status_view_reports_state_without_text() {
    let mut r = Rig::new();
    assert_eq!(r.core.status_view().link, Link::Disconnected);
    r.send(snap([true, false], [58, 27]));
    let v = r.core.status_view();
    assert_eq!(v.link, Link::Connected);
    assert_eq!(v.mute, [MuteView::Muted, MuteView::Live]);
    assert_eq!(v.gain_db, [Some(58), Some(27)]);
    assert_eq!(v.untested_firmware, None);
}

#[test]
fn the_notice_is_stored_only_when_spoken_and_not_repeated_after_restart() {
    let mut r = Rig::new();
    r.core.on_reader_message(untested("9999"));
    let notice = loop {
        let a = r.core.next_announcement().expect("the notice is queued");
        if a.untested_notice {
            break a;
        }
        r.core.announcement_done(a.id);
    };
    assert!(!r.core.settings_json().contains("9999"), "not spoken yet");
    assert!(r.core.announcement_done(notice.id));
    let stored = r.core.settings_json();
    assert!(
        stored.contains("\"notified_firmware\":\"9999\""),
        "{stored}"
    );

    // A new run that loads the stored text.
    let clock = ManualClock::new();
    let mut again = Core::new(Box::new(clock), Settings::default());
    again.apply_settings_json(&stored).unwrap();
    again.on_reader_message(untested("9999"));
    while let Some(a) = again.next_announcement() {
        assert!(!a.untested_notice, "repeated for the same firmware");
        again.announcement_done(a.id);
    }
    // A different firmware is announced again.
    again.on_reader_message(untested("9998"));
    let mut seen = false;
    while let Some(a) = again.next_announcement() {
        seen |= a.untested_notice;
        again.announcement_done(a.id);
    }
    assert!(seen);
}
