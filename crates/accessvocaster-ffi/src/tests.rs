//! Tests of the C interface, driven the way Swift drives it. A fake launcher
//! stands in for the reader: no process, no USB.

use super::*;
use accessvocaster_core::{LaunchError, ProcessEvent, ReaderProcess};
use std::cell::RefCell;
use std::collections::VecDeque;
use std::rc::Rc;

const UNTESTED: &str =
    include_str!("../../../fixtures/reader-lines/valid_snapshot_untested_firmware.json");
const TESTED: &str = include_str!("../../../fixtures/reader-lines/valid_snapshot_tested.json");
const HEADER: &str = include_str!("../include/accessvocaster.h");
const SOURCE: &str = include_str!("lib.rs");

type Queue = Rc<RefCell<VecDeque<ProcessEvent>>>;

struct FakeLauncher {
    queue: Queue,
    panic_on_launch: bool,
}
struct FakeProcess(Queue);

impl ReaderLauncher for FakeLauncher {
    fn launch(&mut self) -> Result<Box<dyn ReaderProcess>, LaunchError> {
        assert!(!self.panic_on_launch, "simulated internal panic");
        Ok(Box::new(FakeProcess(self.queue.clone())))
    }
}
impl ReaderProcess for FakeProcess {
    fn try_next(&mut self) -> Option<ProcessEvent> {
        self.0.borrow_mut().pop_front()
    }
    fn kill(&mut self) {}
}

#[derive(Debug, PartialEq)]
enum Rec {
    Announcement {
        id: u64,
        text: String,
        key: String,
        notice: bool,
    },
    Status(i32),
    Settings(String),
    Persist(String),
}

#[derive(Default)]
struct Log(RefCell<Vec<Rec>>);

fn log_of<'a>(user: *mut c_void) -> &'a Log {
    // SAFETY: the tests pass a pointer to a Log that outlives every call.
    unsafe { &*user.cast::<Log>() }
}
fn text_of(p: *const c_char) -> String {
    // SAFETY: the interface passes zero ended strings, valid in the callback.
    unsafe { CStr::from_ptr(p) }.to_str().unwrap().to_owned()
}
extern "C" fn on_announcement(user: *mut c_void, a: *const AvAnnouncement) {
    // SAFETY: valid for the duration of the callback.
    let a = unsafe { &*a };
    log_of(user).0.borrow_mut().push(Rec::Announcement {
        id: a.id,
        text: text_of(a.text),
        key: text_of(a.phrase_key),
        notice: a.untested_notice == 1,
    });
}
extern "C" fn on_status(user: *mut c_void, s: *const AvStatus) {
    // SAFETY: valid for the duration of the callback.
    log_of(user)
        .0
        .borrow_mut()
        .push(Rec::Status(unsafe { (*s).kind }));
}
extern "C" fn on_settings(user: *mut c_void, j: *const c_char) {
    log_of(user).0.borrow_mut().push(Rec::Settings(text_of(j)));
}
extern "C" fn on_persist(user: *mut c_void, j: *const c_char) {
    log_of(user).0.borrow_mut().push(Rec::Persist(text_of(j)));
}

struct Rig {
    handle: *mut AvCore,
    queue: Queue,
    log: Box<Log>,
    now: u64,
}

impl Rig {
    fn new() -> Self {
        Self::build(false)
    }

    fn build(panic_on_launch: bool) -> Self {
        let queue = Queue::default();
        let handle = new_with(Box::new(FakeLauncher {
            queue: queue.clone(),
            panic_on_launch,
        }));
        let mut log = Box::<Log>::default();
        let table = AvCallbacks {
            announcement: Some(on_announcement),
            status_changed: Some(on_status),
            settings_changed: Some(on_settings),
            notice_seen_persist: Some(on_persist),
        };
        let user = std::ptr::from_mut::<Log>(&mut log).cast::<c_void>();
        // SAFETY: a live handle and a valid table; the log outlives the rig.
        assert_eq!(
            unsafe { av_set_callbacks(handle, &raw const table, user) },
            0
        );
        let rig = Self {
            handle,
            queue,
            log,
            now: 0,
        };
        // Setting the callbacks reports the first status: not connected.
        assert_eq!(rig.take(), vec![Rec::Status(STATUS_NOT_CONNECTED)]);
        rig
    }

    /// Finish each announcement as the Swift sink does, so the next one is
    /// delivered. Returns everything received, in order.
    fn finish_announcements(&self) -> Vec<Rec> {
        let mut all = Vec::new();
        for _ in 0..8 {
            let got = self.take();
            let ids: Vec<u64> = got
                .iter()
                .filter_map(|r| match r {
                    Rec::Announcement {
                        id, notice: false, ..
                    } => Some(*id),
                    _ => None,
                })
                .collect();
            all.extend(got);
            if ids.is_empty() {
                break;
            }
            for id in ids {
                // SAFETY: a live handle, one thread.
                unsafe { av_on_announcement_done(self.handle, id) };
            }
        }
        all.extend(self.take());
        all
    }

    fn feed(&self, line: &str) {
        self.queue
            .borrow_mut()
            .push_back(ProcessEvent::Line(line.trim().as_bytes().to_vec()));
    }

    fn poll(&mut self) -> i32 {
        self.now += 50;
        // SAFETY: a live handle, one thread.
        unsafe { av_poll(self.handle, self.now) }
    }

    fn take(&self) -> Vec<Rec> {
        std::mem::take(&mut *self.log.0.borrow_mut())
    }

    fn settings(&self) -> String {
        let mut buf = [0 as c_char; 1024];
        // SAFETY: a live handle and a writable buffer of the stated size.
        let n = unsafe { av_settings_get(self.handle, buf.as_mut_ptr(), buf.len()) };
        assert!(n > 0);
        text_of(buf.as_ptr())
    }

    fn set_settings(&self, json: &str) -> i32 {
        let c = CString::new(json).unwrap();
        // SAFETY: a live handle and a zero ended string.
        unsafe { av_settings_set(self.handle, c.as_ptr()) }
    }
}

impl Drop for Rig {
    fn drop(&mut self) {
        // SAFETY: freeing the handle made in `build`; a second free is
        // refused, so this is safe even after a test freed it.
        unsafe { av_free(self.handle) };
    }
}

fn status_kind(h: *mut AvCore) -> i32 {
    let mut s = std::mem::MaybeUninit::<AvStatus>::uninit();
    // SAFETY: writable memory for one AvStatus.
    let code = unsafe { av_get_status(h, s.as_mut_ptr()) };
    assert!(code == AV_OK || code == AV_ERR_FAILED);
    // SAFETY: av_get_status wrote the struct on both codes above.
    unsafe { s.assume_init() }.kind
}

#[test]
fn version_is_the_same_in_the_header_and_the_library() {
    assert_eq!(av_abi_version(), ABI_VERSION);
    assert!(HEADER.contains(&format!("#define AV_ABI_VERSION {ABI_VERSION}u")));
}

/// The function names in the Rust source and in the header, both sorted.
fn exported_and_declared(source: &str, header: &str) -> (Vec<String>, Vec<String>) {
    let mut exported: Vec<String> = source
        .lines()
        .filter_map(|l| {
            let l = l.trim_start();
            let rest = l
                .strip_prefix("pub unsafe extern \"C\" fn ")
                .or_else(|| l.strip_prefix("pub extern \"C\" fn "))?;
            Some(rest.split('(').next()?.to_owned())
        })
        .collect();
    let mut declared: Vec<String> = header
        .lines()
        .filter(|l| {
            !l.starts_with(' ') && !l.starts_with("typedef") && l.contains("av_") && l.contains('(')
        })
        .filter_map(|l| l.split('(').next()?.rsplit(['*', ' ']).next())
        .filter(|n| n.starts_with("av_"))
        .map(str::to_owned)
        .collect();
    exported.sort_unstable();
    declared.sort_unstable();
    (exported, declared)
}

#[test]
fn header_declares_every_exported_function_and_nothing_else() {
    let (exported, declared) = exported_and_declared(SOURCE, HEADER);
    assert!(exported.len() >= 14, "{exported:?}");
    assert_eq!(exported, declared, "the header and src/lib.rs differ");
}

#[test]
fn the_output_state_values_in_the_header_match_the_source() {
    for (name, value, arm) in [
        ("AV_OUTPUT_AVAILABLE", 0, "0 => OutputState::Available"),
        ("AV_OUTPUT_LOST", 1, "_ => OutputState::Lost"),
        (
            "AV_OUTPUT_NONE_CHOSEN",
            2,
            "c.no_output_chosen = state == 2",
        ),
        ("AV_OUTPUT_CHOSEN", 3, "3 => OutputState::Chosen"),
    ] {
        assert!(
            HEADER.contains(&format!("#define {name} {value}\n")),
            "{name} is not {value} in the header"
        );
        assert!(SOURCE.contains(arm), "the source has no `{arm}`");
    }
}

#[test]
fn the_drift_check_fails_when_one_side_has_an_extra_function() {
    // A function only in the header.
    let header = format!("{HEADER}\nint32_t av_invented(av_core *core);\n");
    let (exported, declared) = exported_and_declared(SOURCE, &header);
    assert_ne!(exported, declared, "an extra header function must be seen");
    // A function only in the source.
    let source = format!(
        "{SOURCE}\npub unsafe extern \"C\" fn av_secret(core: *mut AvCore) -> i32 {{ 0 }}\n"
    );
    let (exported, declared) = exported_and_declared(&source, HEADER);
    assert_ne!(exported, declared, "an extra source function must be seen");
}

#[test]
fn a_time_that_goes_backwards_is_ignored() {
    let rig = Rig::new();
    // SAFETY: a live handle, one thread.
    unsafe {
        assert_eq!(av_poll(rig.handle, 10_000), AV_OK);
        assert_eq!(av_poll(rig.handle, 5), AV_OK);
        // SAFETY: the registry holds this live handle.
        assert_eq!(
            accessvocaster_core::Clock::now_ms(&(*rig.handle).clock),
            10_000
        );
    }
}

#[test]
fn null_and_unknown_handles_are_refused() {
    let null = std::ptr::null_mut::<AvCore>();
    let bogus = 0x10 as *mut AvCore;
    for h in [null, bogus] {
        // SAFETY: refused before any use, which is what is tested.
        unsafe {
            assert_eq!(av_poll(h, 1), AV_ERR_NULL);
            assert_eq!(av_on_sleep(h), AV_ERR_NULL);
            assert_eq!(av_on_wake(h), AV_ERR_NULL);
            assert_eq!(av_on_output_state_changed(h, 0), AV_ERR_NULL);
            assert_eq!(av_on_announcement_done(h, 1), AV_ERR_NULL);
            assert_eq!(av_set_silenced(h, 1), AV_ERR_NULL);
            assert_eq!(av_request_status_speech(h), AV_ERR_NULL);
            assert_eq!(av_request_test_announcement(h), AV_ERR_NULL);
            assert_eq!(av_settings_get(h, std::ptr::null_mut(), 0), AV_ERR_NULL);
            assert_eq!(
                av_set_callbacks(h, std::ptr::null(), std::ptr::null_mut()),
                AV_ERR_NULL
            );
            assert_eq!(av_get_status(h, std::ptr::null_mut()), AV_ERR_NULL);
            assert_eq!(av_free(h), AV_ERR_NULL);
        }
    }
}

#[test]
fn a_freed_handle_is_refused_and_a_double_free_is_safe() {
    let rig = Rig::new();
    let h = rig.handle;
    // SAFETY: the first free is valid; the later calls are the refusals tested.
    unsafe {
        assert_eq!(av_free(h), AV_OK);
        assert_eq!(av_free(h), AV_ERR_NULL);
        assert_eq!(av_poll(h, 5), AV_ERR_NULL);
    }
}

#[test]
fn settings_set_reports_validation_and_changes_nothing_on_error() {
    let rig = Rig::new();
    let before = rig.settings();
    assert_eq!(rig.set_settings("{\"reminder_seconds\":4}"), 3);
    assert_eq!(rig.set_settings("{\"speech\":7}"), 2);
    assert_eq!(rig.set_settings("nonsense"), 1);
    assert_eq!(rig.set_settings("{\"version\":9}"), 4);
    assert_eq!(rig.settings(), before);
    assert!(rig.take().iter().all(|r| !matches!(r, Rec::Settings(_))));
    assert_eq!(rig.set_settings("{\"reminder_seconds\":60}"), 0);
    let got = rig.take();
    assert!(
        got.iter()
            .any(|r| matches!(r, Rec::Settings(j) if j.contains("\"reminder_seconds\":60")))
    );
    // Not UTF-8.
    let bad = [0xFF_u8, 0xFE, 0];
    // SAFETY: a live handle and a zero ended byte string.
    assert_eq!(
        unsafe { av_settings_set(rig.handle, bad.as_ptr().cast()) },
        AV_ERR_UTF8
    );
}

#[test]
fn settings_get_truncates_like_snprintf() {
    let rig = Rig::new();
    let full = rig.settings();
    let mut small = [0x55 as c_char; 8];
    // SAFETY: a live handle and a writable buffer of the stated size.
    let n = unsafe { av_settings_get(rig.handle, small.as_mut_ptr(), small.len()) };
    assert_eq!(usize::try_from(n).unwrap(), full.len());
    assert_eq!(text_of(small.as_ptr()), full[..7]);
}

#[test]
fn an_internal_panic_is_caught_and_stops_the_core() {
    let mut rig = Rig::build(true);
    assert_eq!(rig.poll(), AV_ERR_FAILED);
    assert_eq!(rig.take(), vec![Rec::Status(STATUS_FAILED)]);
    assert_eq!(status_kind(rig.handle), STATUS_FAILED);
    assert_eq!(rig.poll(), AV_ERR_FAILED);
    // SAFETY: a live handle, one thread.
    unsafe {
        assert_eq!(av_request_test_announcement(rig.handle), AV_ERR_FAILED);
        assert_eq!(av_on_wake(rig.handle), AV_ERR_FAILED);
    }
    assert!(rig.take().is_empty(), "no further callbacks after failure");
}

#[test]
fn connection_untested_notice_then_persist_in_order_and_strings_are_copied() {
    let mut rig = Rig::new();
    assert_eq!(rig.poll(), AV_OK);
    assert!(rig.take().is_empty(), "nothing changed yet");
    rig.feed(UNTESTED);
    rig.poll();
    let got = rig.finish_announcements();
    // The announcement comes before the status change that went with it.
    let first_status = got
        .iter()
        .position(|r| matches!(r, Rec::Status(_)))
        .unwrap();
    assert!(matches!(got[0], Rec::Announcement { .. }));
    assert!(first_status > 0, "{got:?}");
    assert_eq!(got[first_status], Rec::Status(STATUS_RUNNING));
    let notice = got
        .iter()
        .find_map(|r| match r {
            Rec::Announcement {
                id,
                text,
                notice: true,
                ..
            } => Some((*id, text.clone())),
            _ => None,
        })
        .expect("the notice is announced");
    assert!(notice.1.contains("1770"), "{}", notice.1);
    // Spoken: the core asks the front end to store the settings once.
    // SAFETY: a live handle, one thread.
    assert_eq!(
        unsafe { av_on_announcement_done(rig.handle, notice.0) },
        AV_OK
    );
    let persisted = rig.take();
    let json = match persisted.iter().find(|r| matches!(r, Rec::Persist(_))) {
        Some(Rec::Persist(j)) => j.clone(),
        _ => panic!("no persist callback: {persisted:?}"),
    };
    assert!(json.contains("\"notified_firmware\":\"1770\""), "{json}");

    // A restart with the stored text: no repeat for the same firmware.
    let mut again = Rig::new();
    assert_eq!(again.set_settings(&json), 0);
    again.poll();
    again.take();
    again.feed(UNTESTED);
    again.poll();
    assert!(
        again
            .finish_announcements()
            .iter()
            .all(|r| !matches!(r, Rec::Announcement { notice: true, .. })),
        "the notice repeated for the same firmware"
    );
    // A different firmware is announced.
    let mut other = Rig::new();
    assert_eq!(other.set_settings(&json), 0);
    other.poll();
    other.take();
    other.feed(&UNTESTED.replace("1770", "1771"));
    other.poll();
    assert!(
        other
            .finish_announcements()
            .iter()
            .any(|r| matches!(r, Rec::Announcement { notice: true, .. }))
    );
}

#[test]
fn a_tested_firmware_has_no_notice_and_status_reads_running() {
    let mut rig = Rig::new();
    rig.poll();
    rig.take();
    rig.feed(TESTED);
    rig.poll();
    let got = rig.take();
    assert!(
        got.iter()
            .all(|r| !matches!(r, Rec::Announcement { notice: true, .. }))
    );
    assert_eq!(status_kind(rig.handle), STATUS_RUNNING);
}

#[test]
fn sleep_pauses_and_wake_restores_and_output_states_map_to_status() {
    let mut rig = Rig::new();
    rig.poll();
    rig.feed(TESTED);
    rig.poll();
    rig.take();
    // SAFETY: a live handle, one thread, for the calls below.
    unsafe {
        assert_eq!(av_on_sleep(rig.handle), AV_OK);
        assert_eq!(status_kind(rig.handle), STATUS_PAUSED);
        assert_eq!(av_on_wake(rig.handle), AV_OK);
        assert_eq!(status_kind(rig.handle), STATUS_RUNNING);
        assert_eq!(av_on_output_state_changed(rig.handle, 1), AV_OK);
        assert_eq!(status_kind(rig.handle), STATUS_OUTPUT_LOST);
        assert_eq!(av_on_output_state_changed(rig.handle, 2), AV_OK);
        assert_eq!(status_kind(rig.handle), STATUS_NO_OUTPUT);
        assert_eq!(av_on_output_state_changed(rig.handle, 0), AV_OK);
        assert_eq!(av_set_silenced(rig.handle, 1), AV_OK);
        assert_eq!(status_kind(rig.handle), STATUS_PAUSED);
        assert_eq!(av_set_silenced(rig.handle, 0), AV_OK);
    }
    assert_eq!(status_kind(rig.handle), STATUS_RUNNING);
}

#[test]
fn requests_queue_one_announcement_each_and_silence_blocks_them() {
    let mut rig = Rig::new();
    rig.poll();
    // SAFETY: a live handle, one thread.
    unsafe { av_request_status_speech(rig.handle) };
    let got = rig.take();
    assert!(
        matches!(&got[0], Rec::Announcement { text, .. } if text.contains("Vocaster not connected")),
        "{got:?}"
    );
    // SAFETY: a live handle, one thread.
    unsafe {
        // The status announcement is still "playing": finish it first.
        if let Rec::Announcement { id, .. } = &got[0] {
            av_on_announcement_done(rig.handle, *id);
        }
        av_set_silenced(rig.handle, 1);
        av_request_test_announcement(rig.handle);
    }
    assert!(
        rig.take()
            .iter()
            .all(|r| !matches!(r, Rec::Announcement { .. }))
    );
}

#[test]
fn callbacks_may_be_cleared_and_the_core_keeps_working() {
    let mut rig = Rig::new();
    // SAFETY: a live handle; a null table clears the callbacks.
    assert_eq!(
        unsafe { av_set_callbacks(rig.handle, std::ptr::null(), std::ptr::null_mut()) },
        AV_OK
    );
    assert_eq!(rig.poll(), AV_OK);
    assert!(rig.take().is_empty());
}

#[test]
fn choosing_an_output_after_none_was_chosen_says_nothing() {
    let mut rig = Rig::new();
    rig.poll();
    rig.feed(TESTED);
    rig.poll();
    rig.finish_announcements();
    // SAFETY: a live handle, one thread, for the calls below.
    unsafe {
        assert_eq!(av_on_output_state_changed(rig.handle, 2), AV_OK);
        rig.take();
        assert_eq!(av_on_output_state_changed(rig.handle, 3), AV_OK);
    }
    let got = rig.take();
    assert!(
        got.iter().all(|r| !matches!(r, Rec::Announcement { .. })),
        "choosing an output must not announce: {got:?}"
    );
    assert_eq!(status_kind(rig.handle), STATUS_RUNNING);
    // A device that was lost and returns is announced as resumed.
    // SAFETY: a live handle, one thread.
    unsafe {
        assert_eq!(av_on_output_state_changed(rig.handle, 1), AV_OK);
        rig.take();
        assert_eq!(av_on_output_state_changed(rig.handle, 0), AV_OK);
    }
    let got = rig.take();
    assert!(
        got.iter().any(
            |r| matches!(r, Rec::Announcement { text, .. } if text == "Announcements resumed.")
        )
    );
}
