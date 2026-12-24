//! The C interface to `accessvocaster-core` (include/accessvocaster.h).
//!
//! The only crate that may contain `unsafe`. The rules:
//! - every entry point runs inside `catch_unwind`; a panic never crosses the
//!   boundary, and afterwards the core is failed and every call returns
//!   `AV_ERR_FAILED`;
//! - a handle is an opaque pointer from `av_new`, tracked in a registry, so a
//!   null, stale or already freed handle is refused instead of used;
//! - the core never holds a reference while a callback runs: results are
//!   collected first and delivered after, so a callback may call the core;
//! - strings go to callbacks as borrowed C strings, valid until the callback
//!   returns, and nothing else crosses the boundary.

#![deny(unsafe_op_in_unsafe_fn)]
#![warn(missing_docs)]

use accessvocaster_core::{
    Announcement, BundleLauncher, Core, Link, ManualClock, Mic, MuteView, OutputState, Priority,
    ReaderLauncher, ReaderSupervisor, Settings, SettingsError, SupersedeGroup, ToneId,
};
use std::collections::BTreeSet;
use std::ffi::{CStr, CString, c_char, c_void};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::Mutex;

/// The version of this interface. Swift refuses to start on a mismatch.
pub const ABI_VERSION: u32 = 1;

/// Success.
pub const AV_OK: i32 = 0;
/// Null, stale or freed handle, or a null pointer argument.
pub const AV_ERR_NULL: i32 = -1;
/// The core failed earlier and is stopped.
pub const AV_ERR_FAILED: i32 = -2;
/// Text that is not UTF-8.
pub const AV_ERR_UTF8: i32 = -3;

const STATUS_NO_OUTPUT: i32 = 0;
const STATUS_OUTPUT_LOST: i32 = 1;
const STATUS_NOT_CONNECTED: i32 = 2;
const STATUS_RUNNING: i32 = 3;
const STATUS_PAUSED: i32 = 4;
const STATUS_BUSY: i32 = 5;
const STATUS_FAILED: i32 = 6;

/// Most announcements delivered by one call.
const MAX_ANNOUNCEMENTS_PER_CALL: usize = 16;

/// Handles that are alive. Guards against null, stale and double free.
static LIVE: Mutex<BTreeSet<usize>> = Mutex::new(BTreeSet::new());

/// The state of the core for the front end. No pointers.
#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct AvStatus {
    /// `AV_STATUS_*`.
    pub kind: i32,
    /// Host then Guest: 0 live, 1 muted, 2 unknown.
    pub mute: [i32; 2],
    /// Host then Guest: decibels, or -1 when unknown.
    pub gain_db: [i32; 2],
    /// 0 Host, 1 Guest, -1 unknown.
    pub selection: i32,
    /// Empty, or the untested firmware text.
    pub untested_firmware: [c_char; 33],
}

/// One thing to play. The strings are valid until the callback returns.
#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct AvAnnouncement {
    /// Pass back to `av_on_announcement_done`.
    pub id: u64,
    /// `AV_TONE_*`.
    pub tone: i32,
    /// Phrase key; empty when none.
    pub phrase_key: *const c_char,
    /// Text to show, and to speak when no phrase is cached.
    pub text: *const c_char,
    /// `AV_PRIORITY_*`.
    pub priority: i32,
    /// `AV_GROUP_*`.
    pub group_kind: i32,
    /// 0 Host, 1 Guest, -1 none.
    pub group_mic: i32,
    /// 1 for the untested firmware notice.
    pub untested_notice: i32,
}

/// The callbacks. Copied by `av_set_callbacks`.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct AvCallbacks {
    /// An announcement to play.
    pub announcement: Option<extern "C" fn(*mut c_void, *const AvAnnouncement)>,
    /// The status changed.
    pub status_changed: Option<extern "C" fn(*mut c_void, *const AvStatus)>,
    /// Settings text to store, after `av_settings_set` succeeded.
    pub settings_changed: Option<extern "C" fn(*mut c_void, *const c_char)>,
    /// Settings text to store, after the untested firmware notice was spoken.
    pub notice_seen_persist: Option<extern "C" fn(*mut c_void, *const c_char)>,
}

/// What changed, for the status callback to compare.
#[derive(Clone, Debug, PartialEq, Eq)]
struct StatusKey {
    kind: i32,
    mute: [i32; 2],
    gain_db: [i32; 2],
    selection: i32,
    firmware: String,
}

impl StatusKey {
    fn failed() -> Self {
        Self {
            kind: STATUS_FAILED,
            mute: [2, 2],
            gain_db: [-1, -1],
            selection: -1,
            firmware: String::new(),
        }
    }

    fn to_c(&self) -> AvStatus {
        let mut firmware = [0 as c_char; 33];
        for (slot, b) in firmware
            .iter_mut()
            .zip(self.firmware.bytes().filter(|b| *b != 0).take(32))
        {
            *slot = b as c_char;
        }
        AvStatus {
            kind: self.kind,
            mute: self.mute,
            gain_db: self.gain_db,
            selection: self.selection,
            untested_firmware: firmware,
        }
    }
}

/// Something to deliver to the front end after the core has finished.
enum Out {
    Announcement(Announcement),
    Status(StatusKey),
    Settings(String),
    Persist(String),
}

/// The opaque handle.
pub struct AvCore {
    core: Core,
    supervisor: ReaderSupervisor,
    clock: ManualClock,
    callbacks: AvCallbacks,
    user: *mut c_void,
    failed: bool,
    no_output_chosen: bool,
    last_status: Option<StatusKey>,
}

impl AvCore {
    fn status_key(&self) -> StatusKey {
        if self.failed {
            return StatusKey::failed();
        }
        let v = self.core.status_view();
        let paused = v.silenced || v.asleep;
        let kind = if paused {
            STATUS_PAUSED
        } else if self.no_output_chosen {
            STATUS_NO_OUTPUT
        } else if !v.output_ok {
            STATUS_OUTPUT_LOST
        } else if v.link == Link::Connected {
            STATUS_RUNNING
        } else if v.busy {
            STATUS_BUSY
        } else {
            STATUS_NOT_CONNECTED
        };
        let mute = |m: MuteView| match m {
            MuteView::Live => 0,
            MuteView::Muted => 1,
            MuteView::Unknown => 2,
        };
        StatusKey {
            kind,
            mute: v.mute.map(mute),
            gain_db: v.gain_db.map(|g| g.map_or(-1, i32::from)),
            selection: v.selection.map_or(-1, |m| match m {
                Mic::Host => 0,
                Mic::Guest => 1,
            }),
            firmware: v.untested_firmware.unwrap_or_default(),
        }
    }

    /// Gather announcements and a changed status.
    fn collect(&mut self, out: &mut Vec<Out>) {
        for _ in 0..MAX_ANNOUNCEMENTS_PER_CALL {
            match self.core.next_announcement() {
                Some(a) => out.push(Out::Announcement(a)),
                None => break,
            }
        }
        let key = self.status_key();
        if self.last_status.as_ref() != Some(&key) {
            self.last_status = Some(key.clone());
            out.push(Out::Status(key));
        }
    }
}

fn tone(t: ToneId) -> i32 {
    match t {
        ToneId::None => 0,
        ToneId::Muted => 1,
        ToneId::Unmuted => 2,
        ToneId::Reminder => 3,
        ToneId::GainHost => 4,
        ToneId::GainGuest => 5,
        ToneId::SelectedHost => 6,
        ToneId::SelectedGuest => 7,
        ToneId::EnhanceOn => 8,
        ToneId::EnhanceOff => 9,
        ToneId::AutoGainStart => 10,
        ToneId::AutoGainResult => 11,
        ToneId::Connected => 12,
        ToneId::Disconnected => 13,
        ToneId::OutputResumed => 14,
    }
}

fn priority(p: Priority) -> i32 {
    match p {
        Priority::Reminder => 0,
        Priority::Normal => 1,
        Priority::Status => 2,
        Priority::Mute => 3,
    }
}

fn group(g: SupersedeGroup) -> (i32, i32) {
    let mic = |m: Mic| match m {
        Mic::Host => 0,
        Mic::Guest => 1,
    };
    match g {
        SupersedeGroup::Mute(m) => (0, mic(m)),
        SupersedeGroup::Gain(m) => (1, mic(m)),
        SupersedeGroup::Enhance(m) => (2, mic(m)),
        SupersedeGroup::Selection => (3, -1),
        SupersedeGroup::Reminder(m) => (4, mic(m)),
        SupersedeGroup::Connection => (5, -1),
        SupersedeGroup::None => (6, -1),
    }
}

fn c_string(text: &str) -> CString {
    CString::new(text.replace('\0', "")).unwrap_or_default()
}

/// Deliver collected results through the callbacks, one catch around each so
/// a failure never leaves the boundary.
fn deliver(out: Vec<Out>, callbacks: AvCallbacks, user: *mut c_void) {
    for item in out {
        match item {
            Out::Announcement(a) => {
                if let Some(cb) = callbacks.announcement {
                    let key = c_string(a.phrase_key);
                    let text = c_string(&a.text);
                    let (group_kind, group_mic) = group(a.group);
                    let c = AvAnnouncement {
                        id: a.id,
                        tone: tone(a.tone),
                        phrase_key: key.as_ptr(),
                        text: text.as_ptr(),
                        priority: priority(a.priority),
                        group_kind,
                        group_mic,
                        untested_notice: i32::from(a.untested_notice),
                    };
                    cb(user, &raw const c);
                }
            }
            Out::Status(key) => {
                if let Some(cb) = callbacks.status_changed {
                    let c = key.to_c();
                    cb(user, &raw const c);
                }
            }
            Out::Settings(json) => {
                if let Some(cb) = callbacks.settings_changed {
                    let c = c_string(&json);
                    cb(user, c.as_ptr());
                }
            }
            Out::Persist(json) => {
                if let Some(cb) = callbacks.notice_seen_persist {
                    let c = c_string(&json);
                    cb(user, c.as_ptr());
                }
            }
        }
    }
}

fn is_live(handle: *mut AvCore) -> bool {
    !handle.is_null()
        && LIVE
            .lock()
            .is_ok_and(|set| set.contains(&(handle as usize)))
}

/// Run `f` on a live handle. Returns the code from `f`, or an error code.
///
/// # Safety
/// `handle` is null or a pointer from `av_new`, and no other thread uses the
/// handle at the same time (one serial queue).
unsafe fn run(handle: *mut AvCore, f: impl FnOnce(&mut AvCore, &mut Vec<Out>) -> i32) -> i32 {
    if !is_live(handle) {
        return AV_ERR_NULL;
    }
    // SAFETY: the registry holds only pointers made by Box::into_raw in
    // av_new and not yet freed; the caller guarantees one thread at a time.
    // No callback runs while this reference exists, so a callback that calls
    // the core again cannot alias it.
    let core = unsafe { &mut *handle };
    if core.failed {
        return AV_ERR_FAILED;
    }
    let mut out = Vec::new();
    let result = catch_unwind(AssertUnwindSafe(|| {
        let code = f(core, &mut out);
        core.collect(&mut out);
        code
    }));
    let (code, out) = match result {
        Ok(code) => (code, out),
        Err(_) => {
            core.failed = true;
            core.last_status = Some(StatusKey::failed());
            (AV_ERR_FAILED, vec![Out::Status(StatusKey::failed())])
        }
    };
    let (callbacks, user) = (core.callbacks, core.user);
    // The reference to the core ends here, before any callback runs.
    let _ = catch_unwind(AssertUnwindSafe(|| deliver(out, callbacks, user)));
    code
}

fn new_with(launcher: Box<dyn ReaderLauncher>) -> *mut AvCore {
    let clock = ManualClock::new();
    let core = Core::new(Box::new(clock.clone()), Settings::default());
    let mut supervisor = ReaderSupervisor::new(launcher, Box::new(clock.clone()));
    supervisor.start();
    let handle = Box::into_raw(Box::new(AvCore {
        core,
        supervisor,
        clock,
        callbacks: AvCallbacks::default(),
        user: std::ptr::null_mut(),
        failed: false,
        no_output_chosen: false,
        last_status: None,
    }));
    match LIVE.lock() {
        Ok(mut set) => {
            set.insert(handle as usize);
            handle
        }
        Err(_) => {
            // SAFETY: just made by Box::into_raw above and not shared.
            drop(unsafe { Box::from_raw(handle) });
            std::ptr::null_mut()
        }
    }
}

/// The version of this interface.
#[unsafe(no_mangle)]
pub extern "C" fn av_abi_version() -> u32 {
    ABI_VERSION
}

/// A new core that starts the reader inside the app bundle. Null on failure.
#[unsafe(no_mangle)]
pub extern "C" fn av_new() -> *mut AvCore {
    catch_unwind(|| new_with(Box::new(BundleLauncher::new()))).unwrap_or(std::ptr::null_mut())
}

/// Stop and wait for the reader, then free the core.
///
/// # Safety
/// `core` is null or a pointer from `av_new`, and no other thread uses it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_free(core: *mut AvCore) -> i32 {
    let removed = LIVE
        .lock()
        .is_ok_and(|mut set| set.remove(&(core as usize)));
    if core.is_null() || !removed {
        return AV_ERR_NULL;
    }
    // SAFETY: the registry held this pointer, so it came from Box::into_raw
    // in av_new and is freed only now (removed above, so a second call is
    // refused).
    let boxed = unsafe { Box::from_raw(core) };
    // Dropping the supervisor stops the reader (SIGTERM, then SIGKILL after 1.5 s) and waits for it.
    let _ = catch_unwind(AssertUnwindSafe(|| drop(boxed)));
    AV_OK
}

/// Copy the callback table. A null table clears the callbacks.
///
/// # Safety
/// `core` as for `av_free`; `callbacks` is null or points to a valid table.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_set_callbacks(
    core: *mut AvCore,
    callbacks: *const AvCallbacks,
    user: *mut c_void,
) -> i32 {
    // SAFETY: see the function contract; `callbacks` is read once, by copy.
    let table = if callbacks.is_null() {
        AvCallbacks::default()
    } else {
        unsafe { *callbacks }
    };
    // SAFETY: see the function contract.
    unsafe {
        run(core, |c, _| {
            c.callbacks = table;
            c.user = user;
            AV_OK
        })
    }
}

/// Run the supervisor and the timers. Call about every 50 ms.
///
/// # Safety
/// `core` as for `av_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_poll(core: *mut AvCore, now_ms: u64) -> i32 {
    // SAFETY: see the function contract.
    unsafe {
        run(core, |c, _| {
            c.clock.set(now_ms);
            c.supervisor.poll(&mut c.core);
            c.core.tick();
            AV_OK
        })
    }
}

/// Copy the current status into `out`.
///
/// # Safety
/// `core` as for `av_free`; `out` is null or points to writable memory for
/// one `AvStatus`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_get_status(core: *mut AvCore, out: *mut AvStatus) -> i32 {
    if out.is_null() || !is_live(core) {
        return AV_ERR_NULL;
    }
    // SAFETY: live handle, one thread at a time (function contract).
    let c = unsafe { &*core };
    // A panic here must not cross the boundary; the core is not marked
    // failed because this call only reads.
    match catch_unwind(AssertUnwindSafe(|| c.status_key().to_c())) {
        Ok(status) => {
            // SAFETY: `out` is non-null and writable for one AvStatus (contract).
            unsafe { out.write(status) };
            if c.failed { AV_ERR_FAILED } else { AV_OK }
        }
        Err(_) => AV_ERR_FAILED,
    }
}

/// The computer is going to sleep.
///
/// # Safety
/// `core` as for `av_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_on_sleep(core: *mut AvCore) -> i32 {
    // SAFETY: see the function contract.
    unsafe {
        run(core, |c, _| {
            c.supervisor.on_sleep(&mut c.core);
            AV_OK
        })
    }
}

/// The computer woke.
///
/// # Safety
/// `core` as for `av_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_on_wake(core: *mut AvCore) -> i32 {
    // SAFETY: see the function contract.
    unsafe {
        run(core, |c, _| {
            c.supervisor.on_wake(&mut c.core);
            AV_OK
        })
    }
}

/// The chosen output changed: 0 available, 1 lost, 2 none chosen, 3 the user
/// chose an output (no "resumed" announcement).
///
/// # Safety
/// `core` as for `av_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_on_output_state_changed(core: *mut AvCore, state: i32) -> i32 {
    // SAFETY: see the function contract.
    unsafe {
        run(core, |c, _| {
            c.no_output_chosen = state == 2;
            c.core.on_output_state(match state {
                0 => OutputState::Available,
                3 => OutputState::Chosen,
                _ => OutputState::Lost,
            });
            AV_OK
        })
    }
}

/// The front end finished or abandoned an announcement.
///
/// # Safety
/// `core` as for `av_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_on_announcement_done(core: *mut AvCore, id: u64) -> i32 {
    // SAFETY: see the function contract.
    unsafe {
        run(core, |c, out| {
            if c.core.announcement_done(id) {
                out.push(Out::Persist(c.core.settings_json()));
            }
            AV_OK
        })
    }
}

/// Copy the settings text into `buf` like snprintf. Returns the full length
/// without the final zero, or an error code.
///
/// # Safety
/// `core` as for `av_free`; `buf` is null or writable for `cap` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_settings_get(core: *mut AvCore, buf: *mut c_char, cap: usize) -> i32 {
    // SAFETY: see the function contract.
    unsafe {
        run(core, |c, _| {
            let json = c.core.settings_json();
            let bytes = json.as_bytes();
            if !buf.is_null() && cap > 0 {
                let n = bytes.len().min(cap - 1);
                // Inside the unsafe block of the caller: `buf` is writable
                // for `cap` bytes (function contract) and n + 1 <= cap.
                std::ptr::copy_nonoverlapping(bytes.as_ptr(), buf.cast::<u8>(), n);
                buf.add(n).write(0);
            }
            i32::try_from(bytes.len()).unwrap_or(i32::MAX)
        })
    }
}

/// Validate and apply settings text. 0 on success, else a positive
/// validation code or a negative error code.
///
/// # Safety
/// `core` as for `av_free`; `json` is null or a zero ended string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_settings_set(core: *mut AvCore, json: *const c_char) -> i32 {
    if json.is_null() {
        return AV_ERR_NULL;
    }
    // SAFETY: non-null and zero ended (function contract); copied at once.
    let text = unsafe { CStr::from_ptr(json) }.to_str().map(str::to_owned);
    let Ok(text) = text else {
        return AV_ERR_UTF8;
    };
    // SAFETY: see the function contract.
    unsafe {
        run(core, |c, out| match c.core.apply_settings_json(&text) {
            Ok(()) => {
                out.push(Out::Settings(c.core.settings_json()));
                AV_OK
            }
            Err(SettingsError::Syntax) => 1,
            Err(SettingsError::WrongType(_)) => 2,
            Err(SettingsError::OutOfRange(_)) => 3,
            Err(SettingsError::UnsupportedVersion) => 4,
        })
    }
}

/// "Silence for now": 1 stops announcements and reminders, 0 resumes them.
///
/// # Safety
/// `core` as for `av_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_set_silenced(core: *mut AvCore, silenced: i32) -> i32 {
    // SAFETY: see the function contract.
    unsafe {
        run(core, |c, _| {
            c.core.set_silenced(silenced != 0);
            AV_OK
        })
    }
}

/// "Speak status": queue the status as an announcement.
///
/// # Safety
/// `core` as for `av_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_request_status_speech(core: *mut AvCore) -> i32 {
    // SAFETY: see the function contract.
    unsafe {
        run(core, |c, _| {
            c.core.request_status_speech();
            AV_OK
        })
    }
}

/// Queue a test announcement.
///
/// # Safety
/// `core` as for `av_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn av_request_test_announcement(core: *mut AvCore) -> i32 {
    // SAFETY: see the function contract.
    unsafe {
        run(core, |c, _| {
            c.core.request_test_announcement();
            AV_OK
        })
    }
}

#[cfg(test)]
mod tests;
